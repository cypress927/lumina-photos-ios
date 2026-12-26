import LuminaCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct UploadCenterView: View {
    @Environment(AppSession.self) private var session

    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var manualTargetAlbum: String = ""

    private var uploader: UploadManager { session.uploadManager }

    var body: some View {
        @Bindable var bindableUploader = session.uploadManager

        List {
            Section {
                HStack(spacing: 12) {
                    PhotosPicker(
                        selection: $pickedPhotos,
                        maxSelectionCount: 100,
                        matching: .any(of: [.images, .videos]),
                        photoLibrary: .shared()
                    ) {
                        VStack(spacing: 6) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.title2)
                            Text("从相册选原图")
                                .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)

                    Button {
                        showFileImporter = true
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: "folder.badge.plus")
                                .font(.title2)
                            Text("从文件导入")
                                .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))

                TextField("上传到指定相册（留空不分组）", text: $manualTargetAlbum)
            } header: {
                Text("快捷上传（无损原图 · 0 流量预检）")
            } footer: {
                Text("入队前自动通过 cloud_id 与 128KB quick_hash 对账，库内已有文件 0 流量秒跳；手动选中的云端照片自动拉取无损原图上传并在完成后清理缓存。")
            }

            if let state = uploader.syncState {
                Section("服务端同步状态") {
                    LabeledContent("云端总媒体数", value: "\(state.totalPhotos)")
                    LabeledContent("已绑定 Apple 云端 ID", value: "\(state.cloudIdsCount)")
                    if let latest = state.latestTakenAtMs {
                        LabeledContent("最新媒体拍摄时间", value: LuminaFormatters.formatDateTime(ms: latest))
                    }
                    LabeledContent("本机已同步记录", value: "\(uploader.syncedAssetCount) 项")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("iOS 相册零重传增量备份", systemImage: "iphone.and.arrow.right.outward")
                            .font(.headline)
                        Spacer()
                        Text(uploader.isOnWiFi ? "Wi-Fi 已连接" : "蜂窝网络")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(uploader.isOnWiFi ? .green : .orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background((uploader.isOnWiFi ? Color.green : Color.orange).opacity(0.14), in: Capsule())
                    }

                    Text("支持换新手机 / 重装 App 零重传对账：优先按 PHCloudIdentifier、元数据与 128KB quick_hash 跳过旧图，绝不触发多余 iCloud 下载或上传缩略图。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let phase = uploader.reconcileStatusMessage {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(phase)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    } else if let summary = uploader.lastBackupSummary {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                    }

                    Button {
                        Task {
                            let msg = await uploader.startPhotoLibraryBackup(forceFullReconcile: false)
                            session.showToast(msg)
                        }
                    } label: {
                        HStack {
                            if uploader.isBackingUpLibrary {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "icloud.and.arrow.up")
                            }
                            Text(uploader.isBackingUpLibrary ? "正在对账与扫描..." : "立即增量备份手机原图")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(uploader.isBackingUpLibrary)

                    Button {
                        Task {
                            let msg = await uploader.startPhotoLibraryBackup(forceFullReconcile: true)
                            session.showToast(msg)
                        }
                    } label: {
                        Label("全库零重传对账（换机 / 重装后建账）", systemImage: "arrow.triangle.2.circlepath")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(uploader.isBackingUpLibrary)
                }
                .padding(.vertical, 4)

                Picker("未下载的 iCloud 原图", selection: $bindableUploader.icloudPolicy) {
                    ForEach(ICloudOriginalPolicy.allCases) { policy in
                        Text(policy.title).tag(policy)
                    }
                }

                Text(uploader.icloudPolicy.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("仅在 Wi-Fi 下备份", isOn: $bindableUploader.wifiOnlyBackup)
                Toggle("包含视频文件", isOn: $bindableUploader.includeVideosInBackup)
                Toggle("修图照片优先上传编辑后成片", isOn: $bindableUploader.preferEditedVersion)
                Toggle("宽松匹配转码/压缩副本", isOn: $bindableUploader.looseTranscodeMatch)
                TextField("备份目标相册名（可选，如 iPhone 备份）", text: $bindableUploader.backupAlbumName)

                if uploader.syncedAssetCount > 0 {
                    Button("清空本机已同步缓存", role: .destructive) {
                        uploader.resetSyncedHistory()
                        session.showToast("已清空本机同步缓存（下次对账仍可 0 流量秒跳）")
                    }
                    .font(.subheadline)
                }
            } header: {
                Text("自动备份与原图策略")
            }

            if !uploader.items.isEmpty {
                Section {
                    HStack(spacing: 10) {
                        Button(uploader.isPaused ? "继续队列" : "暂停队列") {
                            uploader.togglePause()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("重试失败") {
                            uploader.retryFailed()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()

                        Button("清理已完成") {
                            uploader.clearFinished()
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    ProgressView(value: uploader.overallProgress)
                        .tint(Color.accentColor)

                    ForEach(uploader.items) { item in
                        uploadItemRow(item)
                    }
                } header: {
                    Text("上传队列 (\(uploader.items.count))")
                }
            }

            if !uploader.serverSessions.isEmpty {
                Section("服务端未完成分片会话（支持断点续传）") {
                    ForEach(uploader.serverSessions) { s in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.filename)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text("\(LuminaFormatters.formatBytes(s.receivedBytes)) / \(LuminaFormatters.formatBytes(s.totalSize))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                Task { await uploader.cancelServerSession(s.uploadId) }
                            } label: {
                                Image(systemName: "xmark.circle")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("上传与备份")
        .task {
            await uploader.refreshServerSessions()
            await uploader.refreshSyncState()
        }
        .refreshable {
            await uploader.refreshServerSessions()
            await uploader.refreshSyncState()
        }
        .onChange(of: pickedPhotos) { _, newValue in
            guard !newValue.isEmpty else { return }
            let batch = newValue
            pickedPhotos = []
            let album = manualTargetAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
            Task {
                await uploader.enqueuePickedPhotos(batch, albumName: album.isEmpty ? nil : album)
                session.showToast("已处理 \(batch.count) 项原图")
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image, .movie, .rawImage],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                let album = manualTargetAlbum.trimmingCharacters(in: .whitespacesAndNewlines)
                uploader.enqueueFileURLs(urls, albumName: album.isEmpty ? nil : album)
                session.showToast("已添加 \(urls.count) 个文件到上传队列")
            }
        }
    }

    private func uploadItemRow(_ item: LocalUploadItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.filename)
                    .font(.subheadline)
                    .lineLimit(1)
                Spacer()
                statusBadge(item.status)
            }

            switch item.status {
            case .downloadingFromICloud(let p):
                ProgressView(value: p)
                    .tint(.cyan)
                Text("正在从 iCloud 拉取无损原图 (\(Int((p * 100).rounded()))%)...")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            case .uploading:
                ProgressView(value: item.totalBytes > 0 ? min(1.0, Double(item.uploadedBytes) / Double(item.totalBytes)) : 0)
                Text("\(LuminaFormatters.formatBytes(item.uploadedBytes)) / \(LuminaFormatters.formatBytes(item.totalBytes))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            case .skippedAlreadyOnServer(let by):
                Text("服务端已存在（\(matchReasonLabel(by))），已 0 流量秒跳并回填云端 ID")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            case .skippedCloudOnly:
                Text("本地仅存缩略图，未上传；原图落地后下次备份自动补传")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            case .failed(let err):
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            default:
                EmptyView()
            }
        }
        .padding(.vertical, 2)
    }

    private func matchReasonLabel(_ by: String?) -> String {
        switch by {
        case "cloud_id": return "Apple 云端 ID 命中"
        case "quick_hash": return "128KB 指纹命中"
        case "blake3": return "BLAKE3 命中"
        case "meta_exact": return "元数据精确命中"
        case "meta_transcode": return "转码副本命中"
        default: return "对账命中"
        }
    }

    @ViewBuilder
    private func statusBadge(_ status: UploadTaskStatus) -> some View {
        switch status {
        case .pending:
            Text("等待中").font(.caption2).foregroundStyle(.secondary)
        case .downloadingFromICloud(let p):
            Text("iCloud \(Int((p * 100).rounded()))%")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.cyan)
        case .uploading:
            Text("上传原图").font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor)
        case .completed(let dup):
            Text(dup ? "秒传去重" : "原图已入库")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.green)
        case .skippedAlreadyOnServer:
            Text("0 流量秒跳")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.mint)
        case .skippedCloudOnly:
            Text("仅在 iCloud · 跳过")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.orange)
        case .failed:
            Text("失败").font(.caption2.weight(.semibold)).foregroundStyle(.red)
        case .cancelled:
            Text("已取消").font(.caption2).foregroundStyle(.secondary)
        }
    }
}
