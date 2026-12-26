# Lumina Photos iOS 客户端

面向 **Lumina 极速个人本地云相册** 的原生 SwiftUI iOS / iPadOS 客户端（iOS 17+，零第三方依赖）。

## 项目结构

```text
lumina-photos-ios/
├── LuminaPhotos.xcodeproj/         # 可直接用 Xcode 打开编译运行的 iOS 工程
├── project.yml                     # 可选 XcodeGen 工程描述文件
├── LuminaCore/                     # 独立 Swift Package（含完整单元测试）
│   ├── Package.swift
│   ├── Sources/LuminaCore/
│   │   ├── Models.swift            # 与 Rust 服务端完全对齐的 Codable 数据模型
│   │   ├── LuminaAPIClient.swift   # 完整 REST API + 零重传对账 + 分片断点续传 + SSE 客户端
│   │   ├── QuickHash.swift         # 128 KiB 跨平台快速采样指纹 (CryptoKit SHA-256)
│   │   ├── ThumbHash.swift         # 纯 Swift 零依赖 ThumbHash 解码器 (RGBA -> CGImage)
│   │   ├── SSEParser.swift         # /api/events 实时事件流解析器
│   │   └── Formatters.swift        # 字节、时长、月份、EXIF、URL 格式化工具
│   └── Tests/LuminaCoreTests/
│       └── LuminaCoreTests.swift   # Swift Testing 单元测试
└── LuminaPhotos/                   # 原生 SwiftUI App 源码
    ├── App/
    │   ├── LuminaPhotosApp.swift   # 应用入口与全局 Toast/主题管理
    │   ├── AppSession.swift        # 全局会话、服务器连接、SSE 自动重连
    │   ├── ImagePipeline.swift     # 内存+磁盘双层 WebP 图片缓存与 ThumbHash 占位视图
    │   └── UploadManager.swift     # 手动上传队列 & iOS 系统相册增量自动备份引擎
    ├── Views/
    │   ├── ServerConnectionView.swift  # 服务器连接、历史记录与局域网诊断提示
    │   ├── MainTabView.swift           # 5 标签主导航（照片 / 搜索 / 探索 / 上传 / 系统）
    │   ├── TimelineView.swift          # 按月分桶懒加载时间轴、多选批处理、密度切换
    │   ├── LightboxView.swift          # 缩放灯箱、视频秒级定位+关键帧条、人脸框、EXIF/OCR 面板
    │   ├── SearchView.swift            # 自然语言+语义+OCR 混合搜索、以图搜图、高级筛选与智能相册
    │   ├── ExploreView.swift           # 相册/智能相册、人物聚类重命名/合并、MapKit 地图足迹、连拍清理
    │   ├── UploadCenterView.swift      # 相册/文件上传、iOS 相册一键增量备份、断点续传会话管理
    │   └── SystemView.swift            # AI 算力调度、模型重载、Autotune 校准、服务端备份与快照恢复
    └── Resources/
        ├── Info.plist                  # 本地网络、相册读写与 HTTP 局域网传输配置
        └── Assets.xcassets             # 主题色与启动背景资源
```

## 核心特性

1. **毫秒级十万图时间轴**：复用服务端 `/api/timeline/buckets` 分桶懒加载，纯 Swift `ThumbHashDecoder` 瞬时渲染模糊占位图，双层内存/磁盘缓存原生解码 WebP 缩略图。
2. **原生灯箱与视频关键帧秒级跳转**：支持双指缩放、双击放大、原图下载保存到 iOS 相册与系统分享；视频直连服务端 `HTTP 206 Partial Content` 分段播放，搜索命中视频时自动跳转到对应秒数，并展示可点击的视频关键帧时间轴与人脸识别框。
3. **多模态混合搜索 & 以图搜图**：支持自然语言与结构化语法（`ocr:` / `is:fav` / `type:video` / `loc:` / `person:`）、实时搜索建议、以图搜图（`/api/search/by-image`）、高级筛选与一键保存智能相册。
4. **原生探索能力**：相册与智能相册、人脸聚类重命名与合并、Apple **MapKit** 地图足迹聚合、256 维视觉相似与连拍一键清理、收藏夹/视频/RAW/回收站管理。
5. **严格原图上传、三层零重传对账与分片断点续传**：
   - 自动解析并上报 iOS `PHCloudIdentifier`（`cloud_asset_id`），增量备份先走 `GET /api/sync/cloud-ids` 与 `POST /api/upload/reconcile`（`blake3` → `cloud_id` → 128 KiB `quick_hash` → 元数据），换新 iPhone 或重装 App 可 0 流量秒跳全部旧图；
   - 严格通过 `PHAssetResourceManager` 导出无损原图，绝不上传低清缩略图；对仅在 iCloud 的照片支持切换「跳过云端（落地后自动补传）」或「限并发流式拉取原图并即刻清理临时缓存」；
   - 大于 4 MiB 文件自动使用 `/api/upload/init` → `chunk` → `complete` 4 MiB 字节级断点续传。
6. **实时 SSE 遥测与镜像级灾备恢复**：监听 `/api/events` 实时更新 AI 索引速率与备份进度；支持调整 AI 调度档位（静默/均衡/全速/暂停）、重新扫描模型、一键硬件校准（Autotune）以及本地/SMB/FTP 快照差异预览、缺失恢复、含索引完整镜像恢复与旧快照修剪。

## 运行与构建

1. 在运行 Lumina 服务端的主机上开启局域网访问：
   ```bash
   ./lumina --host 0.0.0.0 --port 8088
   ```
   或在主机 Web 端「AI 算力与模型」中开启「允许局域网访问」。
2. 使用 Xcode 15.4+ 打开 [LuminaPhotos.xcodeproj](LuminaPhotos.xcodeproj)。
3. 在 Signing & Capabilities 中选择你的 Apple Developer Team，连接 iPhone 或选择 iOS 17+ 模拟器运行即可。
4. 运行核心模块单元测试：
   ```bash
   swift test --package-path LuminaCore
   ```
