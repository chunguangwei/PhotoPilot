# PhotoPilot 1.4.22（83）App Store 更新说明

## 简体中文

修复了 WebDAV 相框在照片成功加载后，仍可能反复显示先前超时提示的问题。

## English (U.S.) What's New

Fixed an issue where a WebDAV frame could keep showing an old timeout message after photos loaded successfully.

## 验证

模拟器播放器回归 6 项通过，其中包括一次超时后下一张照片成功显示并清除旧提示。iPhone 13 使用原 WebDAV 相框实测，第 4 至第 9 张的换图记录均显示提示隐藏。
