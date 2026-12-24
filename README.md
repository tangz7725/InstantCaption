# InstantCaption · 即时字幕

[简体中文](README.zh-CN.md) · [All releases](https://github.com/tangz7725/InstantCaption/releases)

**[Download the Mac DMG · 17.8 MiB](https://github.com/tangz7725/InstantCaption/releases/download/v0.1.0-beta.1/InstantCaption-0.1.0-beta.1-arm64.dmg)** · [SHA-256](https://github.com/tangz7725/InstantCaption/releases/download/v0.1.0-beta.1/SHA256SUMS.txt) · [Beta notes](https://github.com/tangz7725/InstantCaption/releases/tag/v0.1.0-beta.1)

v0.1.0-beta.1 · Apple Silicon · macOS 26+ · Chinese interface · Ad-hoc signed, not notarized. The 1.91 GB translation model is a separate download.

Live bilingual subtitles for **Apple Silicon Macs running macOS 26 or later**. Translate Chinese ↔ English, Chinese ↔ Japanese or Chinese ↔ Korean while watching videos or attending meetings.

![Floating bilingual captions](docs/images/captions.png)

- Select a playing app or all system audio from the menu bar.
- Follow the original and translated captions in a floating window. Scroll back to review recent lines.
- Press **⌥⌘T** to start or stop. Translation uses Metal by default, with a CPU option.

## Install the beta

1. Download the arm64 DMG and SHA256SUMS.txt from the same release. Run `shasum -a 256 -c SHA256SUMS.txt` in the download folder. Drag 即时字幕 to Applications.
2. This beta is ad-hoc signed and has no Apple notarization. If blocked, verify the source and review [Apple’s guidance](https://support.apple.com/en-us/102445).
3. Choose **下载并安装** to fetch Tencent’s [Hy-MT2 Q8_0](https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF) from Hugging Face (1.91 GB), or **导入…** to import the original GGUF or an older app containing it. Keep the old app until import finishes. The model is verified with SHA-256 and stored under `~/Library/Application Support/InstantCaption/Models`.
4. Start playback, choose a language pair and audio source, then allow system audio recording when prompted. The interface is in Chinese. Settings and permissions may need to be reconfigured after upgrading.

## Privacy and limitations

The app processes playback audio locally using Core Audio taps, Silero VAD, SpeechAnalyzer and llama.cpp. It does not record the microphone, save meeting audio or transcripts to disk, or send captions to translation services during ordinary use. Apple speech assets may need an initial download. Browser tabs may share an audio source. Follow meeting consent requirements. Partial captions may change. Check critical numbers and names against the original.

## Build and test

Use native arm64 Xcode command line tools with the macOS 26 SDK. Run from the repository root.

```bash
bash scripts/setup.sh
bash scripts/unit.sh
bash scripts/release.sh 0.1.0-beta.1
```

Setup checks speech assets and builds 即时字幕.app. Install the translation model from the app before running speech and model tests. The release script creates a DMG and checksum in dist. See [testing instructions](README.zh-CN.md) and [benchmarks](Tests/Translation/集成验收.md).

## License

Original work is source-available under [MITNC-1.0](LICENSE). Section 2 excludes Anthropic and other defined parties. This is not an OSI-approved open source license. [Third-party components](THIRD_PARTY_NOTICES.md) retain their own licenses.
