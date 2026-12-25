# Disk Monster · 磁盘小怪兽

Disk Monster 是参考 [tw93 的 Mole](https://github.com/tw93/Mole) 独立实现的 macOS 磁盘清理、空间分析和系统维护工具。项目为学习原生 macOS 开发而做，由维护者以**免费、非商业**的方式发布。使用或自行构建本项目无需付费，应用可直接使用全部功能。

早期版本参考了 Mole for Mac 的产品流程，并借鉴 Mole CLI 的清理与卸载规则。Disk Monster 使用自己的名称、图标、界面和 SwiftUI、AppKit、C 实现，独立维护和发布。感谢 tw93 和 Mole 贡献者。原项目可在 [Mole CLI](https://github.com/tw93/Mole) 和 [Mole for Mac](https://mole.fit/zh/) 了解。

## 功能

| 快捷键 | 模块 | 能做什么 |
| --- | --- | --- |
| ⌘1 | 智能清理 | 检查缓存、日志、构建产物、安装包和本地设备备份，确认后移入废纸篓 |
| ⌘2 | 空间分析 | 用树图或列表浏览目录、找大文件、对比历史增长，支持跨目录多选和撤回最近一次移入废纸篓 |
| ⌘3 | AI 工作区 | 检查开发工具缓存、历史会话元数据、模型和工作树 |
| ⌘4 | 软件管理 | 查看应用及残留、检查更新、检查登录项 |
| ⌘5 | 系统维护 | 预览常规维护计划，按需管理 Spotlight、Time Machine 本地快照和数据库 |
| ⌘6 | 实时监控 | 查看 CPU、内存、电池、磁盘、网络和风扇状态，可启用菜单栏面板 |
| ⌘, | 偏好设置 | 切换简体中文或英文，调整菜单栏指标及文件保护清单 |

空间分析会在一次扫描中去重硬链接和完整共享数据块的 APFS 克隆。部分共享的克隆仍按各自的分配大小估算。

## 本地构建

需要 **macOS 14 或更新版本**和 Xcode。打开 `DiskMonster.xcodeproj`，选择 **DiskMonster** scheme 与 **My Mac**，按 **⌘R**。也可以在仓库目录运行：

```sh
make test
make package
```

`make package` 在 `build/2.0.0/` 生成本地签名的 `.app` 和 ZIP。需要 DMG 时运行 `make dmg`。工程文件已提交，只有修改 `project.yml` 或增删源文件时才需要安装 XcodeGen 并运行 `make generate`。

## 权限与数据

- 常规清理和卸载先展示候选路径。选中的项目会在核对文件身份、运行状态和保护清单后移入废纸篓，清空前可以从访达恢复。
- 扫描仅统计 macOS 授权读取的目录。受限目录会提示读取不完整。部分系统维护和硬件控制由 macOS 在执行时请求授权。
- 扫描、应用规则匹配和系统指标计算在本机进行。主动检查更新、测速或打开外部链接会使用网络。

## 贡献与许可

欢迎通过 [Issues](https://github.com/Jason-Shen2/disk-monster/issues) 提交错误、功能建议或复现步骤，也欢迎提交 Pull Request。报告清理或扫描问题时，请附上 macOS 版本与复现步骤，并隐去个人路径和文件名。

Disk Monster 源码采用 [GNU GPL v3.0](LICENSE)。免费与非商业是本项目的发布定位，第三方使用、修改和再分发以许可证条款为准。

早期提交中的行星贴图来自 [Solar System Scope](https://www.solarsystemscope.com/textures/)，按 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 许可。原贴图保留在历史版本中，早期应用使用 Metal 对其做球面投影和光照处理。

## English

Disk Monster is an independent macOS disk analyzer and maintenance utility inspired by [Mole](https://github.com/tw93/Mole). We publish it as a free, non-commercial learning project. All features are available without payment or activation. Open `DiskMonster.xcodeproj` in Xcode and run the DiskMonster scheme on My Mac. The source is licensed under [GNU GPL v3.0](LICENSE).
