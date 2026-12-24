# 即时字幕的文本翻译对比

以下为迁移前的历史对照，依赖旧版已编译的 base 和原有缓存。当前应用的直接测试命令见项目 README。请在项目根目录执行以下命令，使用本机已下载的依赖。

```bash
.deps/comparison/base > .deps/comparison/base.tsv
python3 Tests/Translation/compare.py hy hy-sub gemma
python3 Tests/Translation/report.py
```

- `cases.tsv` 为自拟样本，编号按文件行号。英语 48 条，其中 1–8 为混合场景，25–36 为会议口语，37–44 为软件技术，45–52 为数字、时间和否定，53–64 为演讲、视频和半句。日语 9–16，韩语 17–24。
- 每个配置预热一次，再按同一顺序测 3 轮。分开加载模型。输入只有单条文本，不共享上一条的语义上下文。两款 GGUF 使用本机回环服务，关闭 Web UI 和云端下载，测试结束关闭进程。计时包含本地 HTTP 往返。每次完整返回才停止计时，未测流式首字时间。
- M2M100 的调用路径见 Baseline.swift，使用迁移前的 Native.cpp 和简体转换。为隔离模型差异，所有多句样本均整段交给模型，绕过字幕应用内部句子拆分、去重及缓存。结果不等同于整套软件对同一音频的表现。
- llama.cpp 官方 macOS arm64 发行版 b13605。Hy-MT2 为 tencent/Hy-MT2-1.8B-GGUF 的 Q8_0，TranslateGemma 为 mradermacher/translategemma-4b-it-GGUF 的 Q8_0 社区转换版。各自使用其模板，提示见 compare.py。未对两者额外做简繁转换。
- 在未打包依赖的其他设备上复现时，需将 llama-server 和配套库放入 .deps/comparison/bin，两份 GGUF 放入 .deps/comparison，另用项目原生依赖编译 Baseline.swift 和 Native.cpp 为 .deps/comparison/base。原始结果及模型下载目录不纳入 Git。
