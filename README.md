![Launchpad · 原汁原味的 macOS 启动台](image/launchpad-banner.webp)

<p align="center">
  <a href="https://github.com/cgl-sd/launchpad/releases/latest"><strong>下载最新版</strong></a>
</p>

Launchpad 把熟悉的启动台带回 macOS 26 和 27。

## 下载安装

打开磁盘映像或解压后，将 `Launchpad.app` 拖入「应用程序」文件夹。

> 当前发布包采用 ad-hoc 签名，未经 Apple 公证。首次打开时，macOS 可能会提示无法验证开发者。

若因此无法打开，确认应用来源可信后，在「终端」执行以下命令，再重新打开应用。

```sh
xattr -d com.apple.quarantine /Applications/Launchpad.app
```

## 更新

从 1.1.1 或更早版本升级时，请先退出 Launchpad，手动安装一次新版。从 1.2.0 起，Launchpad 会在后台检查并下载更新，验签通过后在退出时安装。也可以在「设置 → 关于」点击「检查更新」，下载后选择「安装并重启」。

## 界面预览

| 打开应用 | 滑动翻页 |
| :---: | :---: |
| ![从启动台打开应用](image/launch-app.gif) | ![左右滑动切换应用页面](image/swipe-pages.gif) |
| **打开文件夹** | **图标合并** |
| ![展开和收起文件夹](image/open-folder.gif) | ![将一个应用拖到另一个应用上创建文件夹](image/merge-icons.gif) |
