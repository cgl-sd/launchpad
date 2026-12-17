# Launchpad

一个贴近原生 macOS 启动台的桌面应用：熟悉的图标网格、搜索、文件夹和分页体验，打开即可上手。

![Launchpad 主界面](image/home-liquid-glass.png)

![展开后的文件夹](image/folder-liquid-glass.png)

## 下载安装

到 [Releases](https://github.com/cgl-sd/launchpad/releases/latest) 下载 DMG 或 ZIP，支持 macOS 14 及以上版本（Apple Silicon）。

> 发布包使用 ad-hoc 签名。首次打开如被系统拦截，请在 Finder 中右键应用并选择「打开」。

## 使用

- 点击 Dock 图标或按 ⌃⌥空格打开启动台，按 Esc 或点击空白处收起。
- 直接输入应用名搜索，按回车打开第一个结果。
- 拖动图标可以排序或创建文件夹。
- 按 ⌘, 打开设置，可调整布局、自动整理、背景和快捷键。

## 从源码运行

需要 macOS 14 及以上版本和 Swift 6 工具链。

```sh
./script/build_and_run.sh
```
