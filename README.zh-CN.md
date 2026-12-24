# 即时字幕

适用于 Apple Silicon 和 macOS 26。支持中英、中日、中韩双向语音字幕。应用使用 Core Audio Tap、SpeechAnalyzer、Silero VAD 和 Hy-MT2 1.8B Q8_0。字幕翻译不需要 API 密钥或 Python 环境。

**[下载 Mac 安装包 · 17.8 MiB](https://github.com/tangz7725/InstantCaption/releases/download/v0.1.0-beta.1/InstantCaption-0.1.0-beta.1-arm64.dmg)** · [校验文件](https://github.com/tangz7725/InstantCaption/releases/download/v0.1.0-beta.1/SHA256SUMS.txt) · [Beta 说明](https://github.com/tangz7725/InstantCaption/releases/tag/v0.1.0-beta.1) · [English](README.md)

v0.1.0-beta.1 · Apple Silicon · macOS 26 及以上 · 临时签名，未经 Apple 公证。首次使用需另行下载或导入 1.91 GB 翻译模型。

![双语字幕](docs/images/captions.png)

## 安装

下载 arm64 DMG 和 SHA256SUMS.txt，在下载目录运行 `shasum -a 256 -c SHA256SUMS.txt`。核对来源和校验值后打开 DMG，把“即时字幕”拖入 Applications。此测试版使用临时签名，未经 Apple 公证。若系统阻止打开，先核实来源，再参考 [Apple 说明](https://support.apple.com/zh-cn/102445)。新版应用标识变更，可能需要重新授权和配置。

首次启动选择“下载并安装”，从腾讯在 Hugging Face 的官方仓库获取 Hy-MT2 Q8_0（1.91 GB）。也可通过“导入…”选择对应 GGUF 文件或包含模型的旧版即时字幕.app。升级前请保留旧版直至完成导入。下载支持暂停和继续。模型保存在 `~/Library/Application Support/InstantCaption/Models`，移除应用前可在“模型”窗口删除模型。

## 使用

1. 打开 **即时字幕.app**，在菜单栏选择翻译方向。
2. 先让会议或播放器输出声音，然后选择音源。列表为空时点刷新。浏览器的多个标签可能共用音源。“全部系统音频”也会包含提示音及其他应用。
3. 点 **开启双语字幕**，或按 **⌥⌘T**。首次启动时允许系统录音。若拒绝，可在“系统设置 → 隐私与安全性 → 屏幕与系统录音”中检查授权，然后重新打开应用。命令行测试和双击启动可能分别请求权限。
4. 首次加载时会预热翻译模型。上方是原文，下方是译文。未说完的句子会修订。数字、否定、专有名词建议对照原文确认。
5. 可拖动字幕窗或调整边框大小。打开鼠标穿透后，先关闭穿透再移动。位置异常时点“重置位置”。按 **⌥⌘T** 停止采集，再次按下即可恢复。
6. 默认使用 Metal GPU。若有兼容性问题，在菜单栏勾选“仅用 CPU”。源语言、音源和外观设置会保留。

仅获取所选播放声，不主动打开麦克风。正常使用时应用不写入录音、字幕或会议日志，不调用云端翻译。未安装的系统识别资源需要联网下载。停止后清空当前字幕及待处理队列。不会自动加入会议。请在符合会议规则并获得必要同意后使用。

## 项目结构

| 路径 | 内容 |
|---|---|
| Sources/Tap.swift | 进程分组、音源、私有聚合设备与有界音频缓冲 |
| Sources/Stream.swift、Assets.swift | 识别资源、采样转换、音频输入与转写 |
| Sources/Native.cpp、Engine.swift | llama.cpp、ONNX Runtime 和本地校验 |
| Sources/Subtitle.swift | 预览、句子缓存、时序、去重和最终字幕 |
| Sources/Interface.swift | 菜单栏、全局热键、音源切换和字幕窗口 |
| Sources/Check.swift、Tests | 测试入口、单元测试及独立测试音源 |
| Models、.deps、.build | 本地模型、构建工具和测试产物，不纳入 Git |

## 构建

在项目根目录运行。已安装依赖时只需执行 `bash scripts/build.sh`。请先退出正在使用的应用。构建产物是本机临时签名的 macOS 应用，未公证。分发给其他 Mac 前需要另外处理签名、许可和公证。

全新环境需要 Xcode Command Line Tools 26、网络及数 GB 可用空间。

```bash
bash scripts/setup.sh
```

该脚本下载并校验 GGUF 权重、llama.cpp b13605 的 arm64 动态库和对应头文件、Silero 和 ONNX Runtime，检查四种语言的系统资源并生成应用。旧应用保存在对应的 `.build/package.*/previous.app`。模型下载中断可重跑。首次设置完成后可以将应用整体移至其他位置，不能只复制内部可执行文件。

## 测试

[Hy-MT2 集成验收](Tests/Translation/集成验收.md)记录了英语逐句对比、预热后的文本延迟和语音链路结果。

测试模式仅用于项目目录内运行。普通启动不执行测试。文件测试使用本机合成素材。

```bash
bash scripts/unit.sh
bash scripts/samples.sh
bash scripts/stress.sh
BIN=即时字幕.app/Contents/MacOS/Caption
"$BIN" --benchmark
"$BIN" --benchmark --gpu
"$BIN" --benchmark --gpu --cases Tests/Translation/cases.tsv
"$BIN" --zh-check
"$BIN" --clips
"$BIN" --stress
"$BIN" --soak
```

`--soak` 循环英语样本约 30 分钟。以下两项会低音量播放合成短句，只采集测试进程自身输出。后者显示并保存测试窗口图像。

```bash
"$BIN" --tap-test
"$BIN" --window-test
```

验证独立播放器重启时，在 QA 构建中运行以下步骤。会低音量播放两次合成短句。

```bash
bash scripts/emitter.sh
SWIFT_FLAGS=-DQA OUTPUT=.build/验证.app bash scripts/build.sh
.build/验证.app/Contents/MacOS/Caption --source-test
```

备用识别模型仅用于对比，下载构建脚本另需 Python 3 和 CMake。若本地已有两个已校验模型，可跳过第一条下载命令。对比使用离线整段识别，耗时不能当作流式首字延迟。

```bash
bash scripts/whisper.sh
bash scripts/compare.sh
```

## 模型和依赖

- [Hy-MT2 1.8B Q8_0](https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF) 与 [llama.cpp](https://github.com/ggml-org/llama.cpp/releases/tag/b13605)
- [Silero VAD](https://github.com/snakers4/silero-vad) 与 [ONNX Runtime](https://github.com/microsoft/onnxruntime)
- 可选对比工具 [whisper.cpp](https://github.com/ggml-org/whisper.cpp)

## 许可

原创代码采用 [MITNC-1.0](LICENSE)，排除 Anthropic 等许可指定主体，属于源码可见许可。依赖遵循[各自许可](THIRD_PARTY_NOTICES.md)。
