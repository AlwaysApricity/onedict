# 一典 Onedict

[English](README.md) · **简体中文**

![License](https://img.shields.io/badge/license-Apache--2.0-blue) ![Platform](https://img.shields.io/badge/macOS-13%2B-black) ![Version](https://img.shields.io/badge/version-1.0.0-green)

> 一本安静、漂亮、飞快的 macOS 词典。

一典是一款 macOS 原生词典应用。它加载你**本地的 MDX/MDD 词典文件**,提供极速、极美的查词体验——支持全局划词、收藏、历史、维基百科与真人发音。所有数据只留在你的 Mac 上。

它只信一件事:**简单就是美**,**排印即界面**。词典内容本身就是最美的素材,设计的全部工作,是为文字提供一个安静、精确的舞台,然后消失。

## 截图

> _在此放置截图——双栏主窗口、⌥D 划词 HUD(浅色与深色)、顶部胶囊导航。_

## 功能

- **聚合查询**——多本词典按你的顺序同页展示,顶部胶囊栏一键跳转;支持 `* ?` 通配、词形还原、近似词「你可能想找」。
- **全局划词(⌥D)**——在任意 App(浏览器、PDF、电子书)选中文字,光标旁即浮出释义 HUD。快捷键可自定义。
- **漂亮的阅读**——原生衬线词头,逐词典 CSS 隔离(Shadow DOM),各家词典样式互不串味;支持纯净阅读模式。
- **深色模式**——把浅色词典智能反色成清晰的深色主题(也可关掉,得到原生真彩、柔和米白底的页面)。
- **维基百科**——中/英维基作为在线词典追加在词条末尾,带缓存,离线自动隐藏。
- **发音**——优先 MDD 内嵌真人音频,无则系统 TTS。
- **收藏与历史**——一键收藏,按今天/昨天/更早回看,只存本机。
- **菜单栏迷你搜索**,以及系统**服务**入口。

## 一典刻意*不做*的事

不做闪卡、不做翻译、不做 AI 助手、不做词典商店、不做账户、不做云同步、不做广告。这些「不做」本身就是设计的一部分。

## 系统要求

- macOS 13(Ventura)或更高版本
- 你自己的 `.mdx` / `.mdd` 词典文件(一典**不含**任何词典内容)

## 安装

1. 从 [Releases](../../releases) 页面下载最新的 `.dmg`。
2. 把 **一典 Onedict** 拖进「应用程序」文件夹并打开。
3. 若要使用全局划词(⌥D),首次会提示授予「辅助功能」权限(系统设置 → 隐私与安全性 → 辅助功能)——任何全局热键 App 都需要这一步。

## 从源码构建

需要:**Rust**(stable)、**Xcode 15+**、**XcodeGen**(`brew install xcodegen`)。

```sh
git clone https://github.com/dososo/onedict.git
cd onedict/macos/Onedict
./build-app.sh                 # 构建 Rust 内核 → xcframework → App
open .build/xcode/Build/Products/Debug/Onedict.app
```

跨平台的 Rust 内核在 [`core/`](core/);macOS 原生壳在 [`macos/`](macos/)。

## 词典

一典读取词典爱好者社区通行的 **MDX/MDD** 文件——请自备。一典不分发、不打包、不托管任何词典内容;你加载的词典由你自行负责。

## 隐私

所有数据——词典索引、收藏、历史——只保存在本机 `~/Library/Application Support/Onedict/`,无账号、无遥测、永不上传。仅当你开启维基时,才会向 Wikipedia 请求摘要(可在设置关闭)。

## 许可证

[Apache License 2.0](LICENSE) © 2026 爆裂队长NEXT (BLCaptain)

MDX/MDD 解析内核为该文件格式的**独立 clean-room 实现**(格式本身不受版权保护),不含任何第三方词典内容。

## 作者

**爆裂队长NEXT (BLCaptain)**

- X / Twitter:[@thinkszyg](https://x.com/thinkszyg)
- GitHub:[dososo](https://github.com/dososo)
- 邮箱:blteam2026@outlook.com
