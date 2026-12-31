// Test the real llama context with a deterministic single-microbatch abort.
#include "../Sources/Native.cpp"
#include <cassert>
#include <cstdio>

int main(int argc, char **argv) {
  assert(argc == 2);
  Translator mt(argv[1], false, 2);
  const char *phrase = "좋은 아침입니다.";
  bool aborted = false;
  llama_set_abort_callback(mt.ctx.get(), [](void *p) {
    auto &seen = *static_cast<bool *>(p);
    if (seen) return false;
    seen = true;
    return true;
  }, &aborted);
  const std::string recovered = mt.translate("zh", phrase);
  assert(aborted && llama_n_threads(mt.ctx.get()) == 1);
  // The next request must recover immediately, even after a very short answer.
  const std::string normal = mt.translate("zh", phrase);
  assert(!normal.empty() && normal == recovered && llama_n_threads(mt.ctx.get()) == 2);
  // Cancel after the prompt. The next request must see a valid prefix, no draft text.
  static int calls = 0;
  auto *draft = mt_translate_cancellable(&mt, "zh", "Do not cancel the meeting.", [] {
    return ++calls == 2;
  });
  assert(!draft && calls == 2);
  assert(normal == mt.translate("zh", phrase));
  // Even within a longer answer, restore concurrency after eight steps.
  aborted = false;
  const std::string longer = mt.translate("en",
      "请不要取消星期五上午九点的会议。我们需要在下周三之前完成这个项目的全部测试。");
  assert(aborted && !longer.empty() && llama_n_threads(mt.ctx.get()) == 2);
  std::puts("PASS bounded retry, parallel recovery, cancelled draft and KV reuse");
}
