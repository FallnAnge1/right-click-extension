# 右键拓展

适用于 macOS 访达的右键菜单扩展。支持新建文档、ZIP 压缩和解压、文件整理、批量改名、图片处理和访达标签。

[下载 3.2 安装包（Apple 芯片）](../../releases/download/v3.2/RightClickExtension-3.2-AppleSilicon.zip) · [查看发布页](../../releases/tag/v3.2)

## 安装

1. 解压下载的 ZIP，将「右键拓展.app」拖到「应用程序」。
2. 打开应用，通过设置窗口左下角进入系统的访达扩展设置，启用「右键拓展」。
3. 在桌面或访达里右键使用。

安装包面向 Apple 芯片，构建目标为 macOS 13 或更新版本。此版本使用临时签名，未经过 Apple 公证。ZIP 功能可用系统工具处理，已运行的 MacZip 可用于自动压缩。

## 从源码构建

安装带 macOS SDK 的 Xcode 和 Python 3。在仓库根目录运行：

```sh
python3 build.py
```

构建产物位于 `build/右键拓展.app`。
