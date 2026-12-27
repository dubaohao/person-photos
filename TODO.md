# TODO

## [未完成] macOS 系统「照片」导入面板缩略图加载问题

- **文件**：`PersonPhotos/Features/Library/PhotosLibraryPicker.swift`
- **状态**：多轮调整后仍未彻底修好，用户已要求暂停，先记录待办。
- **现象**（按用户截图）：
  - 「全部照片」部分缩略图能出但偏糊，少数格子仍为占位图；
  - Live 图（`.photoLive`）导入后显示空白/未正常出图；
  - 「电脑壁纸」「共享相册」等系统相簿大量格子停在占位图，无错误提示或重试按钮。
- **已确认事实**：
  - 系统照片授权正常，PhotoKit 确实能返回图像（17/22 张出现过缩略图），不是权限问题；
  - 糊图来自 `.opportunistic` 首个低清回调被当作最终结果缓存；
  - 当前实现已包含：分页加载（每页 40）、高并发门限、`@State` 缩略图缓存、本地优先 + 云端回退、`.highQualityFormat` 高清覆盖、Live 图 `.photo` 静帧资源直读、失败重试按钮、底部 `auth=` 与 PhotoKit 错误码诊断、导出时按文件头识别真实扩展名。
- **建议下一步**：
  1. 先看面板底部诊断行（`auth=...` 与最近一次 `PHImageErrorKey`），拿到具体错误码再改，不要再盲调加载策略；
  2. 必要时给 `PhotosThumbnailLoader` 加逐张请求日志（asset id / deliveryMode / info / 耗时）；
  3. 若 PhotoKit 对该相簿持续不回调，考虑改用 `PHAssetResourceManager` 统一读取 `.photo` 资源 + ImageIO 降采样作为主路径，或提供「从文件导入 / 拖放导入」作为绕行方案。
