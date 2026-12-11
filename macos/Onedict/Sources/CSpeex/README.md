# CSpeex — vendored Ogg/Speex decoder

macOS 的 AVFoundation **没有** Ogg/Speex 解码器（`AVAudioPlayer(data:)` 对 `.spx`
直接返回 `kAudioFileUnsupportedDataFormatError`），而大量 MDict 词典——例如
Collins COBUILD 的 66,624 条发音——把音频存成 Ogg 封装的 Speex。这里内嵌了
Xiph 的解码器源码，让 `sound://xxx.spx` 也能播放。

## 来源

| 库 | 版本 | 目录 | 许可证 |
|---|---|---|---|
| [libogg](https://xiph.org/ogg/) | 1.3.5 | `src/ogg`, `include/ogg` | BSD，见 `LICENSE-libogg` |
| [libspeex](https://xiph.org/speex/) | 1.2.1 | `src/speex`, `include/speex` | BSD，见 `LICENSE-libspeex` |

只取了解码所需的源码（编码器一并编译但未被调用）。`src/speex_shim.c` 是项目
自己的薄封装：`speex_decoder_ctl` 是 C 变参函数，Swift 不能直接调用。
`include/module.modulemap` 把整包暴露成 `import CSpeex`。

## 构建约定

- 编译宏：`FLOATING_POINT`（浮点实现），`EXPORT=`（Speex 用它做可见性标注，
  留空即可；没有 `config.h`）。
- 头文件搜索路径：`include`（公共头）、`src/speex`（内部头）。
- 入口在 `../Onedict/SpeexAudio.swift`：Ogg 解封装 → `speex_decode_int` →
  16-bit PCM → 内存中的 WAV，再交给现有的 `AVAudioPlayer` 链路。

## 升级方式

1. 从 xiph.org 下载对应 tarball；
2. 覆盖 `include/ogg`、`src/ogg`、`include/speex`、`src/speex`（保留本 README 与
   `speex_shim.*`）；
3. 跑一遍 `swift build`，再用一条真实 `.spx` 验证解码。
