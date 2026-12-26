import LuminaCore
import SwiftUI

struct SystemView: View {
    @Environment(AppSession.self) private var session

    @State private var isAutotuning = false
    @State private var isReloadingModels = false
    @State private var autotuneReport: AutotuneReport?
    @State private var cacheSizeBytes: Int64 = 0

    var body: some View {
        @Bindable var bindableSession = session

        List {
            if let status = session.systemStatus {
                let pipeline = session.livePipeline ?? status.pipeline

                Section("图库与存储概览") {
                    LabeledContent("照片总数", value: "\(status.stats.totalPhotos)")
                    LabeledContent("视频 / RAW", value: "\(status.stats.totalVideos) 视频 · \(status.stats.totalRaws) RAW")
                    LabeledContent("人物 / 相册 / 标签", value: "\(status.stats.totalPeople) / \(status.stats.totalAlbums) / \(status.stats.totalTags)")
                    LabeledContent("总磁盘占用", value: LuminaFormatters.formatBytes(status.storage.totalLibraryBytes))
                    LabeledContent("原图 / 缩略图包 / 向量库", value: "\(LuminaFormatters.formatBytes(status.storage.originalsBytes)) / \(LuminaFormatters.formatBytes(status.storage.packsBytes)) / \(LuminaFormatters.formatBytes(status.storage.vectorsBytes))")
                    LabeledContent("离线地理库", value: "\(status.storage.geoPlaces) 地标")
                }

                Section("AI 后台索引调度") {
                    HStack {
                        Label(
                            pipeline.isBusy ? "索引运行中 (\(String(format: "%.1f", pipeline.ratePerSec))/s)" : "索引就绪 · 空闲",
                            systemImage: pipeline.isBusy ? "bolt.fill" : "checkmark.circle.fill"
                        )
                        .foregroundStyle(pipeline.isBusy ? .orange : .green)
                        Spacer()
                        Text("待处理 \(pipeline.pendingJobs)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Picker("调度档位", selection: Binding(
                        get: { pipeline.mode },
                        set: { newMode in
                            Task { await updateThrottle(newMode) }
                        }
                    )) {
                        ForEach(ThrottleMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    LabeledContent("语义 / OCR / 人脸已索引", value: "\(status.stats.indexedClip) / \(status.stats.indexedOcr) / \(status.stats.indexedFace)")

                    HStack {
                        Button("补全 AI 索引") {
                            Task { await triggerReindex("ai") }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()

                        Button("重建全文索引") {
                            Task { await triggerReindex("fulltext") }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Section("AI 模型与硬件性能") {
                    modelRow("CLIP / SigLIP 语义", loaded: status.models.clipLoaded, detail: status.models.clipName ?? status.models.clipBackend)
                    modelRow("RapidOCR 图内文字", loaded: status.models.ocrLoaded, detail: nil)
                    modelRow("SCRFD + ArcFace 人脸", loaded: status.models.faceLoaded, detail: nil)
                    modelRow("FFmpeg 视频关键帧", loaded: status.models.ffmpegAvailable, detail: nil)

                    LabeledContent("主机硬件", value: "\(status.hardware.cpuName) (\(status.hardware.logicalCores) 线程 · \(status.hardware.totalRamMb / 1024) GB)")
                    LabeledContent("当前性能配置", value: "\(status.perf.clipBackend.uppercased()) · 语义 \(status.perf.clipWorkers)W · OCR/人脸 \(status.perf.cpuWorkers)W")

                    Button {
                        Task { await runAutotune() }
                    } label: {
                        HStack {
                            if isAutotuning {
                                ProgressView()
                            } else {
                                Image(systemName: "gauge.with.dots.needle.67percent")
                            }
                            Text(isAutotuning ? "正在实测硬件并校准 (~10s)..." : "一键硬件性能校准 (Autotune)")
                        }
                    }
                    .disabled(isAutotuning)

                    Button {
                        Task { await reloadModels() }
                    } label: {
                        HStack {
                            if isReloadingModels {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                            Text("重新扫描 models/ 目录")
                        }
                    }
                    .disabled(isReloadingModels)

                    if let report = autotuneReport {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("最近校准完成 (\(String(format: "%.1f", report.elapsedSec))s)")
                                .font(.caption.bold())
                            Text("10万向量检索耗时：\(String(format: "%.2f", report.vector100kMs)) ms (\(report.vectorThreads)T)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("服务端灾备与快照") {
                    NavigationLink {
                        BackupManagementView()
                    } label: {
                        HStack {
                            Label("增量备份与快照恢复", systemImage: "externaldrive.badge.timemachine")
                            Spacer()
                            if let bp = session.liveBackupProgress, bp.running {
                                Text("\(Int(bp.fractionCompleted * 100))%")
                                    .font(.caption.monospacedDigit().bold())
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }

                Section("服务端网络") {
                    LabeledContent("本机地址", value: status.network.localUrl)
                    if !status.network.lanUrls.isEmpty {
                        ForEach(status.network.lanUrls, id: \.self) { lan in
                            LabeledContent("局域网地址", value: lan)
                        }
                    }
                    LabeledContent("局域网访问", value: status.network.allowLan ? "已开启" : "已关闭")
                }
            } else {
                Section {
                    ProgressView("正在读取系统状态...")
                }
            }

            Section("客户端设置") {
                LabeledContent("当前服务器", value: session.serverURLString)

                Picker("外观主题", selection: $bindableSession.colorSchemePreference) {
                    ForEach(ColorSchemePreference.allCases) { pref in
                        Text(pref.title).tag(pref)
                    }
                }

                Button {
                    ImagePipeline.shared.clearCache()
                    cacheSizeBytes = ImagePipeline.shared.cacheDiskSizeBytes()
                    session.showToast("已清理本地图片缓存")
                } label: {
                    LabeledContent("清理图片缓存", value: LuminaFormatters.formatBytes(cacheSizeBytes))
                }

                Button("切换 / 断开服务器", role: .destructive) {
                    session.disconnect()
                }
            }
        }
        .navigationTitle("系统")
        .task {
            cacheSizeBytes = ImagePipeline.shared.cacheDiskSizeBytes()
            await session.refreshSystemStatus()
        }
        .refreshable {
            cacheSizeBytes = ImagePipeline.shared.cacheDiskSizeBytes()
            await session.refreshSystemStatus()
        }
    }

    private func modelRow(_ title: String, loaded: Bool, detail: String?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let detail, !detail.isEmpty, loaded {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: loaded ? "checkmark.circle.fill" : "minus.circle")
                .foregroundStyle(loaded ? .green : .secondary)
        }
    }

    private func updateThrottle(_ mode: ThrottleMode) async {
        guard let client = session.client else { return }
        do {
            let next = try await client.setThrottle(mode: mode)
            session.livePipeline = next
            session.showToast("已切换为「\(mode.title)」模式")
        } catch {
            session.showToast(error.localizedDescription)
        }
    }

    private func triggerReindex(_ target: String) async {
        guard let client = session.client else { return }
        do {
            let count = try await client.triggerReindex(target: target)
            session.showToast(target == "fulltext" ? "已重建 \(count) 项全文索引" : "已入队 \(count) 项 AI 索引任务")
            await session.refreshSystemStatus()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }

    private func reloadModels() async {
        guard let client = session.client else { return }
        isReloadingModels = true
        defer { isReloadingModels = false }
        do {
            let (_, jobs) = try await client.reloadModels()
            session.showToast("模型已重载，新增 \(jobs) 项待索引任务")
            await session.refreshSystemStatus()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }

    private func runAutotune() async {
        guard let client = session.client else { return }
        isAutotuning = true
        defer { isAutotuning = false }
        do {
            let report = try await client.runAutotune()
            autotuneReport = report
            session.showToast("性能校准完成并已生效")
            await session.refreshSystemStatus()
        } catch {
            session.showToast("校准失败: \(error.localizedDescription)")
        }
    }
}

// MARK: - Server Backup & Restore Management

struct BackupManagementView: View {
    @Environment(AppSession.self) private var session

    @State private var overview: BackupOverviewResponse?
    @State private var isLoading = false
    @State private var showCreateTarget = false
    @State private var selectedTargetForSnapshots: BackupTargetRecord?

    private var activeProgress: BackupProgress? {
        session.liveBackupProgress ?? overview?.progress
    }

    var body: some View {
        List {
            if let prog = activeProgress, prog.running {
                Section("正在执行任务") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(prog.targetName ?? prog.kind)
                                .font(.headline)
                            Spacer()
                            Button("取消", role: .destructive) {
                                Task {
                                    try? await session.client?.cancelBackupTask()
                                    session.showToast("已发送取消请求")
                                }
                            }
                            .font(.caption)
                        }
                        Text(prog.phase)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ProgressView(value: prog.fractionCompleted)
                        HStack {
                            Text("\(prog.doneFiles)/\(prog.totalFiles) 文件")
                            Spacer()
                            if prog.speedBps > 0 {
                                Text("\(LuminaFormatters.formatBytes(prog.speedBps))/s")
                            }
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("备份目标（本地 / SMB / FTP）") {
                if isLoading && overview == nil {
                    ProgressView("加载备份配置...")
                } else if let targets = overview?.targets, !targets.isEmpty {
                    ForEach(targets) { target in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(target.name, systemImage: target.kind == "ftp" ? "network" : "externaldrive")
                                    .font(.headline)
                                Spacer()
                                Text(target.kind.uppercased())
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                            }

                            Text(target.kind == "ftp" ? "\(target.ftpHost ?? ""):\(target.ftpPort)\(target.remotePath)" : target.remotePath)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            if let lastAt = target.lastBackupAt {
                                Text("上次备份：\(LuminaFormatters.formatDateTime(ms: lastAt)) (\(target.lastStatus ?? "-"))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            HStack(spacing: 10) {
                                Button("立即备份") {
                                    Task { await runBackup(target) }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("快照与恢复") {
                                    selectedTargetForSnapshots = target
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("测试") {
                                    Task { await testTarget(target) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        .padding(.vertical, 4)
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                Task {
                                    try? await session.client?.deleteBackupTarget(id: target.id)
                                    await loadOverview()
                                }
                            }
                        }
                    }
                } else {
                    Text("尚未配置备份目标，点击右上角 + 新增")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if let runs = overview?.runs, !runs.isEmpty {
                Section("最近执行记录") {
                    ForEach(runs.prefix(15)) { run in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("\(run.targetName) · \(run.kind)")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text(run.status)
                                    .font(.caption2.bold())
                                    .foregroundStyle(run.status == "success" ? .green : (run.status == "failed" ? .red : .orange))
                            }
                            Text("传输 \(run.transferredFiles) 文件 (\(LuminaFormatters.formatBytes(run.transferredBytes))) · 跳过 \(run.skippedFiles)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(LuminaFormatters.formatDateTime(ms: run.finishedAt))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .navigationTitle("备份与恢复")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreateTarget = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .task { await loadOverview() }
        .refreshable { await loadOverview() }
        .sheet(isPresented: $showCreateTarget) {
            CreateBackupTargetSheet {
                Task { await loadOverview() }
            }
        }
        .sheet(item: $selectedTargetForSnapshots) { target in
            SnapshotsSheet(target: target)
        }
    }

    private func loadOverview() async {
        guard let client = session.client else { return }
        isLoading = true
        if let resp = try? await client.getBackupOverview() {
            overview = resp
        }
        isLoading = false
    }

    private func testTarget(_ target: BackupTargetRecord) async {
        guard let client = session.client else { return }
        do {
            let msg = try await client.testBackupTarget(id: target.id)
            session.showToast("连接正常: \(msg)")
        } catch {
            session.showToast("测试失败: \(error.localizedDescription)")
        }
    }

    private func runBackup(_ target: BackupTargetRecord) async {
        guard let client = session.client else { return }
        do {
            try await client.triggerBackup(id: target.id)
            session.showToast("已启动「\(target.name)」增量备份")
            await loadOverview()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }
}

private struct CreateBackupTargetSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let onSaved: () -> Void

    @State private var name = ""
    @State private var kind = "local"
    @State private var remotePath = ""
    @State private var ftpHost = ""
    @State private var ftpPort = "21"
    @State private var ftpUser = ""
    @State private var ftpPass = ""
    @State private var includeIndexes = false
    @State private var scheduleEnabled = false
    @State private var retentionCount = 5

    var body: some View {
        NavigationStack {
            Form {
                Section("目标类型") {
                    TextField("名称（如 NAS 备份）", text: $name)
                    Picker("协议", selection: $kind) {
                        Text("本地 / SMB 目录").tag("local")
                        Text("FTP 服务器").tag("ftp")
                    }
                    .pickerStyle(.segmented)
                    TextField(kind == "ftp" ? "远端目录（如 /lumina-backup）" : "服务端本地/SMB 路径", text: $remotePath)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                if kind == "ftp" {
                    Section("FTP 连接") {
                        TextField("主机地址", text: $ftpHost)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        TextField("端口", text: $ftpPort).keyboardType(.numberPad)
                        TextField("用户名", text: $ftpUser)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        SecureField("密码", text: $ftpPass)
                    }
                }

                Section("策略") {
                    Toggle("包含 AI 向量与缩略图索引", isOn: $includeIndexes)
                    Toggle("启用每日定时增量备份", isOn: $scheduleEnabled)
                    Stepper("保留最近 \(retentionCount) 个快照", value: $retentionCount, in: 0...50)
                }
            }
            .navigationTitle("新增备份目标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task { await save() }
                    }
                    .disabled(name.isEmpty || remotePath.isEmpty)
                }
            }
        }
    }

    private func save() async {
        guard let client = session.client else { return }
        let input = BackupTargetInput(
            name: name,
            kind: kind,
            remotePath: remotePath,
            ftpHost: kind == "ftp" ? ftpHost : nil,
            ftpPort: Int(ftpPort) ?? 21,
            ftpUser: kind == "ftp" ? ftpUser : nil,
            ftpPass: kind == "ftp" ? ftpPass : nil,
            includeIndexes: includeIndexes,
            scheduleEnabled: scheduleEnabled,
            scheduleIntervalHours: 24,
            scheduleHour: 3,
            retentionCount: retentionCount
        )
        do {
            _ = try await client.createBackupTarget(input)
            session.showToast("已创建备份目标")
            onSaved()
            dismiss()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }
}

private struct SnapshotsSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let target: BackupTargetRecord

    @State private var snapshots: [RemoteSnapshotSummary] = []
    @State private var isLoading = false
    @State private var diffPreview: SnapshotDiffPreview?
    @State private var restoreIndexes = true
    @State private var confirmFullRestoreSnap: RemoteSnapshotSummary?
    @State private var showPruneConfirm = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("同时恢复全部索引与同步指纹 (restore_indexes)", isOn: $restoreIndexes)
                } footer: {
                    Text("开启后，含索引快照将无损还原向量库、缩略图包、quick_hash 与 Apple 云端 ID，免重跑 AI 且手机端继续零重传同步。")
                }

                Section("远端快照列表") {
                    if isLoading && snapshots.isEmpty {
                        ProgressView("正在读取远端快照列表...")
                    } else if snapshots.isEmpty {
                        Text("远端暂无备份快照")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(snapshots) { snap in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(snap.snapshotId)
                                        .font(.subheadline.monospaced().weight(.semibold))
                                    Spacer()
                                    if snap.hasIndexes {
                                        Text("含全量索引")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.green.opacity(0.14), in: Capsule())
                                    }
                                }

                                Text("\(LuminaFormatters.formatDateTime(ms: snap.createdAt)) · \(snap.totalPhotos) 照片 · \(snap.totalVideos) 视频 · \(LuminaFormatters.formatBytes(snap.totalBytes))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                HStack(spacing: 8) {
                                    Button("差异预览") {
                                        Task {
                                            if let d = try? await session.client?.diffBackupSnapshot(targetId: target.id, snapshotId: snap.snapshotId) {
                                                diffPreview = d
                                            }
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    Button("仅恢复缺失") {
                                        Task {
                                            try? await session.client?.triggerRestore(
                                                targetId: target.id,
                                                snapshotId: snap.snapshotId,
                                                mode: "missing_only",
                                                restoreIndexes: restoreIndexes && snap.hasIndexes
                                            )
                                            session.showToast("已启动缺失文件恢复")
                                            dismiss()
                                        }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)

                                    Button("完整镜像恢复") {
                                        confirmFullRestoreSnap = snap
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(.orange)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("\(target.name) · 快照")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if snapshots.count > 1 {
                        Button("修剪旧快照") {
                            showPruneConfirm = true
                        }
                        .font(.subheadline)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await loadSnapshots() }
            .alert("快照差异预览", isPresented: Binding(
                get: { diffPreview != nil },
                set: { if !$0 { diffPreview = nil } }
            )) {
                Button("确定", role: .cancel) {}
            } message: {
                if let d = diffPreview {
                    Text("快照共 \(d.totalPhotos) 项：本地已有 \(d.alreadyLocal) 项，缺失 \(d.missingLocal) 项（约 \(LuminaFormatters.formatBytes(d.missingBytes))），\(d.hasIndexes ? "包含全量索引" : "仅原图与数据库")。")
                }
            }
            .confirmationDialog(
                "确认执行完整镜像恢复？",
                isPresented: Binding(
                    get: { confirmFullRestoreSnap != nil },
                    set: { if !$0 { confirmFullRestoreSnap = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("启动完整镜像恢复", role: .destructive) {
                    if let snap = confirmFullRestoreSnap {
                        Task {
                            try? await session.client?.triggerRestore(
                                targetId: target.id,
                                snapshotId: snap.snapshotId,
                                mode: "full",
                                restoreIndexes: restoreIndexes && snap.hasIndexes
                            )
                            session.showToast("已启动完整镜像恢复")
                            dismiss()
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将按快照状态镜像还原数据库、相册、人物、标签、同步指纹\(restoreIndexes ? "及全部 AI 索引" : "")（完整本地原图无需重复下载）。")
            }
            .confirmationDialog("修剪远端旧快照？", isPresented: $showPruneConfirm, titleVisibility: .visible) {
                let keep = max(1, target.retentionCount > 0 ? target.retentionCount : 3)
                Button("仅保留最近 \(keep) 个快照", role: .destructive) {
                    Task {
                        if let res = try? await session.client?.pruneBackupSnapshots(targetId: target.id, keepCount: keep) {
                            session.showToast("已清理 \(res.removedSnapshots.count) 个旧快照，回收 \(res.removedObjects) 个孤立对象")
                            await loadSnapshots()
                        }
                    }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func loadSnapshots() async {
        isLoading = true
        if let list = try? await session.client?.listBackupSnapshots(targetId: target.id) {
            snapshots = list
        }
        isLoading = false
    }
}
