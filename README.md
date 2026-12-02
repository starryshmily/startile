# Startile

**Mac 上的磁贴启动器，布局由你决定。**

从屏幕左下角展开，把常用 App、文件夹和网页按自己的习惯摆成磁贴。工作、创作、娱乐可以各用一页。需要找应用时，左侧列表支持中英文和拼音搜索。

[下载 Startile](https://github.com/starryshmily/startile/releases/latest) · [提交反馈](https://github.com/starryshmily/startile/issues/new)

![Startile 演示布局，左侧是应用列表，右侧是按用途整理的多列磁贴](docs/images/startile-preview.png)

## 功能

| 功能 | 可以怎么用 |
| --- | --- |
| **快速唤起** | 鼠标移到左下角，或按默认快捷键 `⌥ Space`。触发角、热区大小与偏移、快捷键和展开动画都可以调整。 |
| **自由排布** | 每行最多 8 组，群组可设各自的每行格数。拖动分组或磁贴时实时预览，既可自动排列，也可手动留空。 |
| **磁贴与文件夹** | 调整磁贴尺寸、图标比例、圆角和间距。底色可随 App 图标自动取色，App 与文件夹名称可分别开关。把 App 拖到另一张 App 磁贴中央可建文件夹。 |
| **多页与锁定** | 通过触控板、横向滚轮、底部箭头或圆点切换。可以跨页移动磁贴，也能单独锁定某一页。 |
| **应用列表** | 拖动分隔线调整宽度，支持 A–Z / Z–A、最近安装、按常用时段给出建议，以及普通隐藏与深度隐藏。 |
| **外观和备份** | 磨砂与液态玻璃可切换，各自调节材质浓度。布局支持本地 JSON 导入与导出。 |

群组可从本地文件夹创建。磁贴可独立改名，网页磁贴支持网站图标、自定义图片或文字。文件夹右下角可拖动调节尺寸。

## 下载与安装

1. 在 [GitHub Releases](https://github.com/starryshmily/startile/releases/latest) 下载最新版 ZIP。系统要求 **macOS 26 或更新版本**，安装包包含 Apple 芯片与 Intel 两种架构。
2. 解压后，将 `Startile.app` 拖入「应用程序」，双击打开。
3. 右键点击面板空白处，选择「打开 Startile 设置」。帮助、反馈、检查更新和支持方式位于「关于」，版本号显示在该页底部。

公开发行包使用临时签名，未做 Apple 公证。若 macOS 拦截打开，可在「系统设置 → 隐私与安全性」查看系统提供的打开选项。

## 隐私

布局、应用使用记录和隐藏设置保存在本机。常规启动、搜索和排布可以离线使用。添加网页并获取网站图标时会请求网站，点击「检查更新」时会查询 GitHub。反馈通过浏览器在 GitHub 提交。

## 源码与许可证

安装 Xcode 后运行 `./scripts/build.sh release`，产物位于 `build/Startile.app`。运行 `swift test` 可执行测试。使用 `STARTILE_UNIVERSAL=1 ./scripts/build.sh release` 可构建通用安装包。

Startile 采用 [MIT 许可证](LICENSE)，复用了 [LaunchUS](https://github.com/baka9981/LaunchUS) 的应用扫描、拼音搜索、触发角等开源代码。
