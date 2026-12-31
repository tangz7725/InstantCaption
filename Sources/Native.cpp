#include "Native.h"
#include <algorithm>
#include <array>
#include <memory>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>
#include <llama.h>
#if defined(__x86_64__)
#include <chrono>
#include <ggml-cpu.h>
#endif
#include <onnxruntime_cxx_api.h>

static thread_local std::string error;
const char *mt_error() { return error.c_str(); }

struct Translator {
  std::unique_ptr<llama_model, decltype(&llama_model_free)> model{nullptr, llama_model_free};
#if defined(__x86_64__)
  // llama_context borrows this pool. Destroy the context before the pool.
  std::unique_ptr<ggml_threadpool, decltype(&ggml_threadpool_free)> pool{nullptr, ggml_threadpool_free};
  using Clock = std::chrono::steady_clock;
  Clock::time_point deadline = Clock::time_point::max();
  int reducedSteps = 0;
  int parallelism = 1;
#endif
  std::unique_ptr<llama_context, decltype(&llama_free)> ctx{nullptr, llama_free};
  std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> greedy{nullptr, llama_sampler_free};
  std::unique_ptr<llama_batch_ext, decltype(&llama_batch_ext_free)> batch{nullptr, llama_batch_ext_free};
  const llama_vocab *vocab;
  std::unordered_map<std::string, std::vector<llama_token>> prefixes;
  std::vector<llama_token> suffix;
  std::string cached_target;
  std::string result;

  std::vector<llama_token> encode(const std::string &s, bool special) const {
    std::vector<llama_token> tokens(s.size() + 8);
    auto n = llama_tokenize(vocab, s.data(), s.size(), tokens.data(), tokens.size(), false, special);
    if (n <= 0) throw std::runtime_error("字幕分词失败");
    tokens.resize(n);
    return tokens;
  }

  Translator(const char *path, bool gpu, int threads) {
    static const bool initialized = [] { llama_backend_init(); return true; }();
    auto mp = llama_model_default_params();
    // With devices == nullptr, llama.cpp initializes Metal even for zero GPU layers.
    static ggml_backend_dev_t cpuOnly[] = {nullptr};
    if (!gpu) mp.devices = cpuOnly;
    mp.n_gpu_layers = gpu ? 99 : 0;
    model.reset(llama_model_load_from_file(path, mp));
    if (!model) throw std::runtime_error("Hy-MT2 模型加载失败");
    vocab = llama_model_get_vocab(model.get());
    auto cp = llama_context_default_params();
    cp.n_ctx = cp.n_batch = 2048;
#if defined(__x86_64__)
    // Limit scratch space without changing the context or the output limit.
    cp.n_ubatch = 64;
    parallelism = threads;
    auto params = ggml_threadpool_params_default(threads);
    params.poll = 0;
    pool.reset(ggml_threadpool_new(&params));
    if (!pool) throw std::runtime_error("无法创建 CPU 线程池");
    cp.abort_callback = [](void *data) {
      auto *self = static_cast<Translator *>(data);
      return self->deadline != Clock::time_point::max() && Clock::now() >= self->deadline;
    };
    cp.abort_callback_data = this;
#endif
    cp.n_threads = cp.n_threads_batch = threads;
    cp.offload_kqv = cp.op_offload = gpu;
    ctx.reset(llama_init_from_model(model.get(), cp));
    greedy.reset(llama_sampler_init_greedy());
    if (!ctx || !greedy) throw std::runtime_error("llama.cpp 初始化失败");
#if defined(__x86_64__)
    llama_attach_threadpool(ctx.get(), pool.get(), nullptr);
#endif
    batch.reset(llama_batch_ext_init(ctx.get()));
    if (!batch) throw std::runtime_error("无法初始化解码缓冲");
    auto makePrefix = [&](const char *instruction) {
      return encode(
          std::string("<｜hy_begin▁of▁sentence｜><｜hy_User｜>") + instruction +
              "，注意只需要输出翻译后的结果，不要额外解释：\n\n",
          true);
    };
    prefixes["zh"] = makePrefix("将以下文本翻译成中文");
    prefixes["en"] = makePrefix("将以下文本翻译为英语");
    prefixes["ja"] = makePrefix("将以下文本翻译为日语");
    prefixes["ko"] = makePrefix("将以下文本翻译为韩语");
    suffix = encode("<｜hy_Assistant｜>", true);
  }

#if defined(__x86_64__)
  // A descheduled worker can stall the other workers at every graph barrier.
  // Only retry a single microbatch: llama.cpp rolls that batch back on abort.
  int decode(size_t count) {
    // Limit reduced concurrency to eight steps of this request. A long draft
    // must not force the next final sentence to run on one thread.
    if (reducedSteps > 0 && --reducedSteps == 0) {
      llama_set_n_threads(ctx.get(), parallelism, parallelism);
    }
    const bool guarded = llama_n_threads(ctx.get()) > 1 && count <= llama_n_ubatch(ctx.get());
    if (guarded) {
      // Prompt processing has much more work than a one-token decode.
      const auto budgetMs = count == 1 ? 400 : 800 + 65 * count;
      deadline = Clock::now() + std::chrono::milliseconds(budgetMs);
    }
    int status = llama_process(ctx.get(), LLAMA_PROCESS_TYPE_DECODE, batch.get());
    deadline = Clock::time_point::max();
    if (guarded && status == 2) {
      const int current = llama_n_threads(ctx.get());
      const int workers = current > 4 ? current - 2 : current - 1;
      reducedSteps = 8;
      llama_set_n_threads(ctx.get(), workers, workers);
      status = llama_process(ctx.get(), LLAMA_PROCESS_TYPE_DECODE, batch.get());
    }
    return status;
  }
#endif

  const char *translate(const char *lang, const char *text, bool (*cancelled)() = nullptr) {
#if defined(__x86_64__)
    if (reducedSteps > 0) {
      reducedSteps = 0;
      llama_set_n_threads(ctx.get(), parallelism, parallelism);
    }
#endif
    // Only cache the fixed instruction. Never interpret speech as control tokens.
    const std::string key = (lang && prefixes.count(lang)) ? lang : "zh";
    const auto &prefix = prefixes.at(key);
    auto tokens = encode(text, false);
    const size_t limit = std::clamp<size_t>(tokens.size() * 4 + 24, 64, 320);
    tokens.insert(tokens.end(), suffix.begin(), suffix.end());
    if (prefix.size() + tokens.size() + limit > llama_n_ctx(ctx.get()))
      throw std::runtime_error("字幕超出模型上下文");
    auto mem = llama_get_memory(ctx.get());
    if (cached_target != key ||
        llama_memory_seq_pos_max(mem, 0) < (llama_pos)prefix.size() - 1 ||
        !llama_memory_seq_rm(mem, 0, prefix.size(), -1)) {
      llama_memory_clear(mem, false);
      tokens.insert(tokens.begin(), prefix.begin(), prefix.end());
      cached_target = key;
    }
    llama_pos pos = llama_memory_seq_pos_max(mem, 0) + 1;
    result.clear();
    for (size_t i = 0; i < limit; ++i) {
#if defined(__x86_64__)
      if (cancelled && cancelled()) throw std::runtime_error("字幕已更新");
#endif
      llama_batch_ext_clear(batch.get());
      int idx = -1;
      for (auto id : tokens) {
        idx = llama_batch_ext_add_token(batch.get(), 0, id);
        if (idx < 0 || !llama_batch_ext_set_pos(batch.get(), idx, &pos))
          throw std::runtime_error("无法设置字幕位置");
        ++pos;
      }
      if (!llama_batch_ext_set_output_logits(batch.get(), idx, true) ||
#if defined(__x86_64__)
          decode(tokens.size()) != 0) {
#else
          llama_process(ctx.get(), LLAMA_PROCESS_TYPE_DECODE, batch.get()) != 0) {
#endif
        llama_memory_clear(mem, false);
        cached_target.clear();
        throw std::runtime_error("llama.cpp 解码失败");
      }
      auto token = llama_sampler_sample(greedy.get(), ctx.get(), -1);
      if (llama_vocab_is_eog(vocab, token) || llama_vocab_is_control(vocab, token))
        return result.c_str();
      char piece[1024];
      int n = llama_token_to_piece(vocab, token, piece, sizeof(piece), 0, false);
      if (n < 0) throw std::runtime_error("译文解码失败");
      result.append(piece, n);
      tokens.assign(1, token);
    }
    throw std::runtime_error("译文超过长度限制");
  }
};
void *mt_open(const char *path, int gpu, int threads) {
  try {
    return new Translator(path, gpu, threads);
  } catch (const std::exception &e) {
    error = e.what();
    return nullptr;
  }
}
const char *mt_translate(void *model, const char *lang, const char *text) {
  try {
    return static_cast<Translator *>(model)->translate(lang, text);
  } catch (const std::exception &e) {
    error = e.what();
    return nullptr;
  }
}
#if defined(__x86_64__)
const char *mt_translate_cancellable(void *model, const char *lang, const char *text, bool (*cancelled)()) {
  try {
    return static_cast<Translator *>(model)->translate(lang, text, cancelled);
  } catch (const std::exception &e) {
    error = e.what();
    return nullptr;
  }
}
#endif
void mt_close(void *m) { delete static_cast<Translator *>(m); }

// Silero 16 kHz: carry a 64-sample context and recurrent state across
// 512-sample frames.
struct Detector {
  Ort::Env env{ORT_LOGGING_LEVEL_ERROR, "VAD"};
  Ort::Session session{nullptr};
  Ort::MemoryInfo mem =
      Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
  float window[576]{}, state[256]{};
  int64_t sr = 16000;
  Detector(const char *path) {
    Ort::SessionOptions opts;
    opts.SetIntraOpNumThreads(1);
    opts.SetInterOpNumThreads(1);
    session = Ort::Session(env, path, opts);
  }
  float score(const float *samples) {
    std::copy_n(samples, 512, window + 64);
    int64_t xShape[] = {1, 576}, hShape[] = {2, 1, 128};
    Ort::Value in[] = {
        Ort::Value::CreateTensor<float>(mem, window, 576, xShape, 2),
        Ort::Value::CreateTensor<float>(mem, state, 256, hShape, 3),
        Ort::Value::CreateTensor<int64_t>(mem, &sr, 1, nullptr, 0)};
    const char *inputs[] = {"input", "state", "sr"},
               *outputs[] = {"output", "stateN"};
    auto out = session.Run(Ort::RunOptions{nullptr}, inputs, in, 3, outputs, 2);
    if (out[1].GetTensorTypeAndShapeInfo().GetElementCount() != 256)
      throw std::runtime_error("Invalid VAD state");
    std::copy_n(out[1].GetTensorData<float>(), 256, state);
    std::copy_n(window + 512, 64, window);
    return out[0].GetTensorData<float>()[0];
  }
};
void *vad_open(const char *path) {
  try {
    return new Detector(path);
  } catch (const std::exception &e) {
    error = e.what();
    return nullptr;
  }
}
float vad_score(void *v, const float *samples) {
  try {
    return static_cast<Detector *>(v)->score(samples);
  } catch (const std::exception &e) {
    error = e.what();
    return -1;
  }
}
void vad_close(void *v) { delete static_cast<Detector *>(v); }
