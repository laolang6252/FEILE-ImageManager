# FEILE 图片管理器 / FEILE Image Manager

[中文](#中文) · [English](#english)

![FEILE 图片管理器主界面 / FEILE Image Manager main window](docs/screenshot-main.jpg)

<p align="center"><img src="docs/workspaces-abc.png" width="420" alt="A、B、C 三个独立工作台 / Three independent A/B/C workspaces"></p>

## 中文

FEILE 图片管理器是一款面向电商素材的轻量图片浏览器，提供 **Windows 和 macOS 版本**。产品原图、详情页素材、设计稿可以分配到 **A、B、C 三个独立工作台**，按需单独打开或同时浏览。同一套工具就能处理多个素材目录，无需再下载安装多个图片浏览器。

- **低内存占用**。按需生成和加载缩略图，限制内存缓存开销，避免浏览时把整批原图载入内存。**Windows x64 v0.3.3 单实例实测占用不到 80 MB**。这是 Windows 单实例的实测结果，实际占用会随素材和操作变化。
- **三个独立入口，共用磁盘缩略图缓存**。A、B、C 分别保留各自的工作台状态，可同时运行。重复浏览同一批素材时可以复用缩略图。
- **为电商素材浏览设计**。macOS 版支持目录树、收藏夹、文件夹与图片混排、侧栏大图预览、Shift 拖动框选和批量复制。

| 平台 | 下载与使用 |
| --- | --- |
| Windows x64 | [v0.3.3 Windows 便携版](https://github.com/laolang6252/FEILE-ImageManager/releases/tag/v0.3.3)。完整解压后打开「素材查看A.exe」「素材查看B.exe」或「素材查看C.exe」。ZIP 已包含 .NET 运行组件。 |
| macOS 15+ / Intel x86_64 | [下载 ABC 安装包](downloads/FEILE_ImageManager_0.3.3_macOS_x86_64_ABC.dmg)。打开 DMG，把三个应用拖进「应用程序」。[源码与构建说明](macOS/) |

## English

FEILE Image Manager is a lightweight image browser for e-commerce assets, available for **Windows and macOS**. Keep original product photos, listing images, and design files in **three independent workspaces, A, B, and C**. Open any workspace on its own or run all three side by side. One app covers multiple asset folders, so there’s no need to install several image browsers.

- **Memory-efficient browsing.** Thumbnails are loaded on demand, and the in-memory thumbnail cache is bounded to keep browsing lightweight. **A single instance of Windows x64 v0.3.3 used under 80 MB of memory in testing.** Actual usage varies with the assets and workload.
- **Separate launchers with a shared on-disk thumbnail cache.** A, B, and C keep their own workspace state and reuse cached thumbnails when browsing the same assets.
- **Designed for e-commerce workflows.** The macOS edition includes a directory tree, favorites, a grid that shows folders and images together, a side preview pane, Shift-drag selection, and batch copying.

| Platform | Download and install |
| --- | --- |
| Windows x64 | [v0.3.3 portable release](https://github.com/laolang6252/FEILE-ImageManager/releases/tag/v0.3.3). Extract the entire ZIP and launch `素材查看A.exe`, `素材查看B.exe`, or `素材查看C.exe`. The .NET runtime is included. |
| macOS 15+ / Intel x86_64 | [Download the A/B/C installer](downloads/FEILE_ImageManager_0.3.3_macOS_x86_64_ABC.dmg). Open the DMG and drag all three apps into Applications. [Source and build instructions](macOS/) |
