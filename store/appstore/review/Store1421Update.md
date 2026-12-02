# PhotoPilot 1.4.21（82）App Store 更新资料

## 简体中文版本说明

- NAS 暂时无法播放时，可以重新选片、重试或返回相框列表。
- 配置 WebDAV 或 SMB 时，目录选择页会显示当前选中的目录数。保存时会显示处理状态，失败后可在原页重试。

## English (U.S.) What's New

- If a NAS frame can’t play its photos, you can choose other photos, retry playback, or return to the Frames tab.
- The SMB and WebDAV folder picker shows your selection and displays progress while saving the source. If setup fails, you can retry from the same screen.

## App Review Notes

PhotoPilot works with photos stored on the device without an account. NAS sources are optional. When a frame has no playable photos, the player offers Choose display content, Retry, and Back. During SMB or WebDAV setup, select a folder and tap Done. The picker displays progress while the source is saved and indexed. If the operation fails, the selection stays on screen and Done becomes available again.

## 验证范围

iPhone 13 使用原有 WebDAV 来源复测了连续播放和保存现有目录。首次未选择目录和索引失败后重试使用隔离测试数据验证。SMB 适配器使用夹具验证。
