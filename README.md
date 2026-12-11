# 右键拓展

给 macOS 访达和桌面右键菜单加上常用工具。右键空白处可以新建文档，选中文件后可以直接压缩、改名、转换图片，或移动到收藏的目录。

**当前版本 3.2 · Apple 芯片**

[下载安装包](https://github.com/FallnAnge1/right-click-extension/releases/download/v3.2/RightClickExtension-3.2-AppleSilicon.zip) · [查看发布页](https://github.com/FallnAnge1/right-click-extension/releases/tag/v3.2)

## 界面截图

### 设置与两级菜单预览

在设置里打开或关闭命令，预览桌面空白处、选中文件、图片或压缩包时的菜单。精简模式可以自行调整一级菜单的常驻项和顺序。

![右键拓展深色设置窗口，右侧展开新建文件子菜单](docs/screenshots/settings.png)

### 批量改名

支持加前缀、替换文字和连续编号。确认前可对照新旧名称，改动内容会高亮，同名冲突会标出。最近一次批量改名可以撤销。

![批量改名预览，三个测试文件将连续编号为 01、02 和 03](docs/screenshots/batch-rename.png)

### 图片转 PDF

多选图片后，拖动左侧手柄调整页序，再生成一份 PDF。

![图片转 PDF 窗口，显示两张可拖动排序的示例图片](docs/screenshots/images-to-pdf.png)

## 主要功能

| 场景 | 功能 |
| --- | --- |
| 新建文档 | 创建 TXT、Word、Excel 和 PowerPoint 文件，也可先命名。办公文档用系统默认应用打开，或只在访达中选中。 |
| 压缩与解压 | 自动压缩优先调用已运行的 MacZip，也可使用系统 ZIP。系统压缩和解压可自动选中生成的项目。其他压缩格式可交给默认应用打开。 |
| 文件整理 | 复制、移动、剪切粘贴、按文件名建文件夹并移入原文件。支持撤销最近一次移动。 |
| 文件信息 | 拷贝路径、带或不带扩展名的名称、含名称和修改日期的文件清单，也可查看所选项目的总大小。 |
| 图片与标签 | 转换为 JPG、调整图片大小和画质、合成 PDF、批量追加访达标签。 |
| 常用目录 | 从右键收藏文件夹，拖动调整顺序。收藏可用于打开目录、复制和移动。 |

## 安装

1. [下载 ZIP 安装包](https://github.com/FallnAnge1/right-click-extension/releases/download/v3.2/RightClickExtension-3.2-AppleSilicon.zip)，解压后将「右键拓展.app」拖到「应用程序」。
2. 打开「右键拓展」，通过设置窗口左下角进入系统的访达扩展设置，启用「右键拓展」。
3. 在桌面空白处右键，选择「新建文件 → TXT 文本」试用。

安装包面向 Apple 芯片，构建目标为 macOS 13 或更新版本。此版本使用临时签名，未经过 Apple 公证。

## 从源码构建

安装带 macOS SDK 的 Xcode 和 Python 3，然后在仓库根目录运行：

```sh
python3 build.py
```

构建产物位于 `build/右键拓展.app`。
