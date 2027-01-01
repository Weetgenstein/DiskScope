# DiskScope

原生 macOS 磁盘空间分析工具。扫描本地磁盘或文件夹，用多栏、矩形树图和旭日图查看空间去向，并可分析每个应用的占用。默认离线，不自动删除任何文件。

- 系统要求：macOS 14 或更高版本，Apple Silicon。实测环境为 macOS 27.3、M1 Pro。
- 技术：Swift 6、SwiftUI、AppKit、C（getattrlistbulk）、系统 SQLite。没有第三方依赖。

## 下载

在 [Releases](https://github.com/Weetgenstein/DiskScope/releases/latest) 下载 `DiskScope-1.0.3.dmg`，打开后把 DiskScope 拖入“应用程序”。

应用没有经过 Apple 公证，第一次打开会被 macOS 拦下。确认安装包来自上面的页面后，打开“系统设置 → 隐私与安全性”，在页面下方点“仍要打开”。也可以按 [BUILD.md](BUILD.md) 自行编译。

## 开始使用

1. 打开 DiskScope。
2. 选择磁盘或文件夹，或把文件夹拖进窗口。
3. macOS 询问文件访问权限时，由你决定是否允许。

**第一次使用，请看图文教程：[中文](Documentation/使用教程.md)，[English](Documentation/Tutorial.md)。**

功能参考：[中文](Documentation/使用说明.md)，[English](Documentation/UserGuide.md)。

## 文档

| 文件 | 内容 |
| --- | --- |
| [BUILD.md](BUILD.md) | 编译、测试、打包 |
| [Documentation/Signing.md](Documentation/Signing.md) | 签名、权限与安装 |
| [ARCHITECTURE.md](ARCHITECTURE.md) | 模块、数据流、关键设计 |
| [PRIVACY.md](PRIVACY.md) | 隐私与联网行为 |
| [LIMITATIONS.md](LIMITATIONS.md) | 已知限制与未验证事项 |

## 目录

```
DiskScope/            应用源代码
DiskScopeTests/       单元测试与集成测试
DiskScopeUITests/     界面测试
Benchmarks/           基准程序
Scripts/              工程生成、签名核验、基准、打包脚本
Config/               签名与 Info.plist 配置
```

## 许可证

[MIT](LICENSE)
