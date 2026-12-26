import Foundation
import LuminaCore
import Network
import Observation
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum ICloudOriginalPolicy: String, CaseIterable, Identifiable {
    case skipCloudOnly
    case downloadOriginal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .skipCloudOnly: return "跳过云端（仅传本地原图）"
        case .downloadOriginal: return "自动从 iCloud 拉取原图"
        }
    }

    var description: String {
        switch self {
        case .skipCloudOnly:
            return "本地只有缩略图时直接跳过且不标记已同步；绝不上传缩略图，等原图下载到本地后下次自动补传。"
        case .downloadOriginal:
            return "先经服务端零重传对账跳过已存在旧图（0 字节触发 iCloud），仅对真正新增项流式拉取原图上传并即刻删缓存。"
        }
    }
}

enum UploadTaskStatus: Equatable {
    case pending
    case downloadingFromICloud(Double)
    case uploading
    case completed(duplicate: Bool)
    case skippedAlreadyOnServer(String?)
    case skippedCloudOnly
    case failed(String)
    case cancelled

    var isFinished: Bool {
        switch self {
        case .completed, .skippedAlreadyOnServer, .skippedCloudOnly, .cancelled: return true
        default: return false
        }
    }

    var isActiveOrWaiting: Bool {
        switch self {
        case .pending, .downloadingFromICloud, .uploading: return true
        default: return false
        }
    }
}

@Observable
final class LocalUploadItem: Identifiable {
    let id = UUID()
    let filename: String
    var totalBytes: Int64
    let fileURL: URL?
    let phAssetLocalIdentifier: String?
    let cloudAssetId: String?
    var quickHash: String?
    let albumName: String?
    let lastModifiedMs: Int64?
    let allowICloudDownload: Bool

    var uploadedBytes: Int64 = 0
    var status: UploadTaskStatus = .pending

    var progress: Double {
        switch status {
        case .completed, .skippedAlreadyOnServer:
            return 1.0
        case .downloadingFromICloud(let p):
            return min(1.0, max(0.0, p)) * 0.45
        case .uploading:
            guard totalBytes > 0 else { return 0.5 }
            let uploadFraction = min(1.0, max(0.0, Double(uploadedBytes) / Double(totalBytes)))
            return allowICloudDownload ? (0.45 + uploadFraction * 0.55) : uploadFraction
        default:
            return 0
        }
    }

    init(
        filename: String,
        totalBytes: Int64,
        fileURL: URL? = nil,
        phAssetLocalIdentifier: String? = nil,
        cloudAssetId: String? = nil,
        quickHash: String? = nil,
        albumName: String? = nil,
        lastModifiedMs: Int64? = nil,
        allowICloudDownload: Bool = false
    ) {
        self.filename = filename
        self.totalBytes = totalBytes
        self.fileURL = fileURL
        self.phAssetLocalIdentifier = phAssetLocalIdentifier
        self.cloudAssetId = cloudAssetId
        self.quickHash = quickHash
        self.albumName = albumName
        self.lastModifiedMs = lastModifiedMs
        self.allowICloudDownload = allowICloudDownload
    }
}

private enum AssetExportError: LocalizedError {
    case cloudOnlySkipped
    case assetNotFound
    case noOriginalResource

    var errorDescription: String? {
        switch self {
        case .cloudOnlySkipped: return "原图仅在 iCloud，已按策略跳过"
        case .assetNotFound: return "无法在系统相册中找到该照片"
        case .noOriginalResource: return "未找到可用的原始照片或视频资源"
        }
    }
}

private struct BackupCandidate {
    let asset: PHAsset
    let resource: PHAssetResource
    let localId: String
    let cloudId: String?
    let filename: String
    let fileSize: Int64
    let takenAtMs: Int64
    let width: Int
    let height: Int
    let durationMs: Int64?
    let isLocal: Bool
}

/// Manages original-only manual uploads, 3-tier zero-reupload sync reconciliation,
/// and incremental iOS Camera Roll backup to Lumina.
@MainActor
@Observable
final class UploadManager {
    private static let syncedAssetsKey = "lumina.ios.syncedAssetIds.v1"
    private static let wifiOnlyKey = "lumina.ios.backupWifiOnly"
    private static let includeVideosKey = "lumina.ios.backupIncludeVideos"
    private static let targetAlbumKey = "lumina.ios.backupAlbumName"
    private static let icloudPolicyKey = "lumina.ios.icloudOriginalPolicy"
    private static let preferEditedKey = "lumina.ios.preferEditedVersion"
    private static let looseTranscodeKey = "lumina.ios.looseTranscodeMatch"

    var items: [LocalUploadItem] = []
    var isPaused: Bool = false
    var isBackingUpLibrary: Bool = false
    var reconcileStatusMessage: String?
    var serverSessions: [UploadSessionInfo] = []
    var syncState: SyncStateResponse?

    // Backup & Original Preferences
    var wifiOnlyBackup: Bool {
        didSet { UserDefaults.standard.set(wifiOnlyBackup, forKey: Self.wifiOnlyKey) }
    }
    var includeVideosInBackup: Bool {
        didSet { UserDefaults.standard.set(includeVideosInBackup, forKey: Self.includeVideosKey) }
    }
    var backupAlbumName: String {
        didSet { UserDefaults.standard.set(backupAlbumName, forKey: Self.targetAlbumKey) }
    }
    var icloudPolicy: ICloudOriginalPolicy {
        didSet { UserDefaults.standard.set(icloudPolicy.rawValue, forKey: Self.icloudPolicyKey) }
    }
    var preferEditedVersion: Bool {
        didSet { UserDefaults.standard.set(preferEditedVersion, forKey: Self.preferEditedKey) }
    }
    var looseTranscodeMatch: Bool {
        didSet { UserDefaults.standard.set(looseTranscodeMatch, forKey: Self.looseTranscodeKey) }
    }

    var syncedAssetCount: Int { syncedAssetIds.count }
    var lastBackupSummary: String?
    var lastScanSkippedCloudCount: Int = 0
    var lastScanZeroTrafficSkippedCount: Int = 0
    var isOnWiFi: Bool = true

    private var syncedAssetIds: Set<String>
    private var client: LuminaAPIClient?
    private var onBatchCompleted: ((Int) -> Void)?
    private var activeCount: Int = 0
    private var activeICloudDownloads: Int = 0
    private let maxConcurrentUploads: Int = 3
    private let maxConcurrentICloudDownloads: Int = 2
    private var sessionAddedCount: Int = 0
    private let pathMonitor = NWPathMonitor()
    private let monitorQueue = DispatchQueue(label: "lumina.network.monitor")

    init() {
        let savedIds = UserDefaults.standard.stringArray(forKey: Self.syncedAssetsKey) ?? []
        self.syncedAssetIds = Set(savedIds)
        self.wifiOnlyBackup = UserDefaults.standard.object(forKey: Self.wifiOnlyKey) as? Bool ?? true
        self.includeVideosInBackup = UserDefaults.standard.object(forKey: Self.includeVideosKey) as? Bool ?? true
        self.backupAlbumName = UserDefaults.standard.string(forKey: Self.targetAlbumKey) ?? ""
        let rawPolicy = UserDefaults.standard.string(forKey: Self.icloudPolicyKey) ?? ICloudOriginalPolicy.skipCloudOnly.rawValue
        self.icloudPolicy = ICloudOriginalPolicy(rawValue: rawPolicy) ?? .skipCloudOnly
        self.preferEditedVersion = UserDefaults.standard.object(forKey: Self.preferEditedKey) as? Bool ?? false
        self.looseTranscodeMatch = UserDefaults.standard.object(forKey: Self.looseTranscodeKey) as? Bool ?? false

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor in
                self?.isOnWiFi = wifi
            }
        }
        pathMonitor.start(queue: monitorQueue)
    }

    func configure(client: LuminaAPIClient, onBatchCompleted: @escaping (Int) -> Void) {
        self.client = client
        self.onBatchCompleted = onBatchCompleted
        Task { await refreshSyncState() }
    }

    var activeOrPendingCount: Int {
        items.filter { $0.status.isActiveOrWaiting }.count
    }

    var overallProgress: Double {
        let relevant = items.filter {
            switch $0.status {
            case .cancelled, .skippedCloudOnly: return false
            default: return true
            }
        }
        guard !relevant.isEmpty else { return 0 }
        let total = relevant.reduce(0.0) { $0 + $1.progress }
        return total / Double(relevant.count)
    }

    func refreshSyncState() async {
        guard let client else { return }
        if let state = try? await client.getSyncState() {
            syncState = state
        }
    }

    // MARK: - Manual Enqueue (Original-First + Pre-Upload Zero-Traffic Reconcile)

    func enqueuePickedPhotos(_ pickerItems: [PhotosPickerItem], albumName: String? = nil) async {
        let stagingDir = stagingDirectory()
        let authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let canUsePhotoKit = (authStatus == .authorized || authStatus == .limited)

        let localIds = pickerItems.compactMap(\.itemIdentifier)
        let cloudMap = canUsePhotoKit ? resolveCloudIdentifiers(for: localIds) : [:]

        var newlyAdded: [LocalUploadItem] = []

        for pickerItem in pickerItems {
            // Prefer direct PHAssetResource original export (zero transcoding, preserves HEIC/RAW/MOV & full EXIF)
            if canUsePhotoKit,
               let assetId = pickerItem.itemIdentifier,
               let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: nil).firstObject,
               let resource = selectPrimaryOriginalResource(for: asset) {
                let filename = resource.originalFilename
                let estimatedSize = (resource.value(forKey: "fileSize") as? Int64) ?? 0
                let tsMs = Int64((asset.creationDate ?? Date()).timeIntervalSince1970 * 1000)

                let item = LocalUploadItem(
                    filename: filename,
                    totalBytes: estimatedSize,
                    fileURL: nil,
                    phAssetLocalIdentifier: assetId,
                    cloudAssetId: cloudMap[assetId],
                    albumName: albumName,
                    lastModifiedMs: tsMs,
                    allowICloudDownload: true
                )
                items.insert(item, at: 0)
                newlyAdded.append(item)
                continue
            }

            // Fallback when PhotoKit full identifier isn't available
            do {
                guard let data = try await pickerItem.loadTransferable(type: Data.self) else { continue }
                let ext = pickerItem.supportedContentTypes.first?.preferredFilenameExtension ?? "heic"
                let baseName = pickerItem.itemIdentifier?.split(separator: "/").first.map(String.init) ?? UUID().uuidString.prefix(8).description
                let filename = "IMG_\(baseName).\(ext)"
                let tempURL = stagingDir.appendingPathComponent("\(UUID().uuidString)_\(filename)")
                try data.write(to: tempURL, options: .atomic)
                let qh = LuminaQuickHash.compute(data: data)
                let item = LocalUploadItem(
                    filename: filename,
                    totalBytes: Int64(data.count),
                    fileURL: tempURL,
                    phAssetLocalIdentifier: pickerItem.itemIdentifier,
                    cloudAssetId: pickerItem.itemIdentifier.flatMap { cloudMap[$0] },
                    quickHash: qh,
                    albumName: albumName,
                    lastModifiedMs: Int64(Date().timeIntervalSince1970 * 1000),
                    allowICloudDownload: true
                )
                items.insert(item, at: 0)
                newlyAdded.append(item)
            } catch {
                let failed = LocalUploadItem(filename: "所选媒体", totalBytes: 0)
                failed.status = .failed("读取文件失败: \(error.localizedDescription)")
                items.insert(failed, at: 0)
            }
        }

        await precheckManualItems(newlyAdded)
        pumpQueue()
    }

    func enqueueFileURLs(_ urls: [URL], albumName: String? = nil) {
        let stagingDir = stagingDirectory()
        var newlyAdded: [LocalUploadItem] = []

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let filename = url.lastPathComponent
                let dest = stagingDir.appendingPathComponent("\(UUID().uuidString)_\(filename)")
                try FileManager.default.copyItem(at: url, to: dest)
                let attrs = try FileManager.default.attributesOfItem(atPath: dest.path)
                let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                let modDate = (attrs[.modificationDate] as? Date) ?? Date()
                let qh = try? LuminaQuickHash.compute(fileURL: dest)
                let item = LocalUploadItem(
                    filename: filename,
                    totalBytes: size,
                    fileURL: dest,
                    quickHash: qh,
                    albumName: albumName,
                    lastModifiedMs: Int64(modDate.timeIntervalSince1970 * 1000)
                )
                items.insert(item, at: 0)
                newlyAdded.append(item)
            } catch {
                let failed = LocalUploadItem(filename: url.lastPathComponent, totalBytes: 0)
                failed.status = .failed("复制文件失败: \(error.localizedDescription)")
                items.insert(failed, at: 0)
            }
        }

        Task {
            await precheckManualItems(newlyAdded)
            pumpQueue()
        }
    }

    /// Pre-upload reconcile for manually picked photos / files so existing items skip with 0 bytes transferred.
    private func precheckManualItems(_ batch: [LocalUploadItem]) async {
        guard let client, !batch.isEmpty else { return }

        var reqItems: [ReconcileItem] = []
        var byKey: [String: LocalUploadItem] = [:]

        for item in batch where item.status == .pending {
            let key = item.id.uuidString
            byKey[key] = item

            var width: Int? = nil
            var height: Int? = nil
            var durationMs: Int64? = nil
            var isStub = false

            if let assetId = item.phAssetLocalIdentifier,
               let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: nil).firstObject {
                width = asset.pixelWidth
                height = asset.pixelHeight
                if asset.mediaType == .video && asset.duration > 0 {
                    durationMs = Int64((asset.duration * 1000.0).rounded())
                }
                if let res = selectPrimaryOriginalResource(for: asset) {
                    isStub = !isResourceLocallyAvailable(res)
                }
            }

            reqItems.append(ReconcileItem(
                clientId: key,
                cloudId: item.cloudAssetId,
                filename: item.filename,
                fileSize: item.totalBytes > 0 ? item.totalBytes : nil,
                takenAtMs: item.lastModifiedMs,
                width: width,
                height: height,
                durationMs: durationMs,
                quickHash: item.quickHash,
                isCloudStub: isStub
            ))
        }

        guard !reqItems.isEmpty else { return }
        if let resp = try? await client.reconcileSync(ReconcileRequest(items: reqItems, looseTranscodeMatch: looseTranscodeMatch)) {
            for dec in resp.results where dec.action == .skip {
                if let item = byKey[dec.clientId] {
                    item.status = .skippedAlreadyOnServer(dec.matchBy)
                    item.uploadedBytes = item.totalBytes
                    if let tempURL = item.fileURL {
                        try? FileManager.default.removeItem(at: tempURL)
                    }
                    if let assetId = item.phAssetLocalIdentifier {
                        markSynced(assetId)
                    }
                }
            }
            persistSyncedAssetIds()
        }
    }

    // MARK: - iOS Photo Library Incremental Backup (3-Tier Zero-Reupload Reconciliation)

    func startPhotoLibraryBackup(forceFullReconcile: Bool = false) async -> String {
        guard let client else { return "未连接到 Lumina 服务器" }
        if wifiOnlyBackup && !isOnWiFi {
            return "已开启仅 Wi-Fi 备份，当前非 Wi-Fi 网络"
        }

        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return "请在 iOS 设置中授予相册访问权限"
        }

        isBackingUpLibrary = true
        reconcileStatusMessage = "正在读取系统相册索引..."
        defer {
            isBackingUpLibrary = false
            reconcileStatusMessage = nil
        }

        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: fetchOptions)

        // 1. Collect candidate assets not yet in local synced set (or all assets on forceFullReconcile)
        var rawAssets: [(PHAsset, PHAssetResource)] = []
        assets.enumerateObjects { asset, _, _ in
            if !self.includeVideosInBackup && asset.mediaType == .video { return }
            if asset.mediaType != .image && asset.mediaType != .video { return }
            if !forceFullReconcile && self.syncedAssetIds.contains(asset.localIdentifier) { return }
            let alreadyQueued = self.items.contains {
                $0.phAssetLocalIdentifier == asset.localIdentifier && !$0.status.isFinished
            }
            if alreadyQueued { return }
            guard let primary = self.selectPrimaryOriginalResource(for: asset) else { return }
            rawAssets.append((asset, primary))
        }

        if rawAssets.isEmpty {
            await refreshSyncState()
            lastBackupSummary = "所有相册原图均已同步"
            return lastBackupSummary!
        }

        // 2. Fetch server known cloud_asset_ids (gzipped) + resolve iOS PHCloudIdentifiers in batches
        reconcileStatusMessage = "正在拉取服务端云端 ID 映射..."
        let serverCloudIds = (try? await client.listSyncCloudIds())?.cloudIds ?? [:]

        reconcileStatusMessage = "正在解析本机 iCloud 标识 (\(rawAssets.count) 项)..."
        let localIds = rawAssets.map { $0.0.localIdentifier }
        let localToCloud = resolveCloudIdentifiers(for: localIds)

        var zeroTrafficSkipped = 0
        var pendingReconcile: [BackupCandidate] = []

        for (asset, resource) in rawAssets {
            let localId = asset.localIdentifier
            let cloudId = localToCloud[localId]

            // Tier 0: Local O(1) hit against server's `cloud_asset_id` map (0 network roundtrips, 0 iCloud downloads!)
            if let cloudId, serverCloudIds[cloudId] != nil {
                markSynced(localId)
                zeroTrafficSkipped += 1
                continue
            }

            let isLocal = isResourceLocallyAvailable(resource)
            let size = (resource.value(forKey: "fileSize") as? Int64) ?? 0
            let tsMs = Int64((asset.creationDate ?? Date()).timeIntervalSince1970 * 1000)
            let durMs: Int64? = (asset.mediaType == .video && asset.duration > 0)
                ? Int64((asset.duration * 1000.0).rounded())
                : nil

            pendingReconcile.append(BackupCandidate(
                asset: asset,
                resource: resource,
                localId: localId,
                cloudId: cloudId,
                filename: resource.originalFilename,
                fileSize: size,
                takenAtMs: tsMs,
                width: asset.pixelWidth,
                height: asset.pixelHeight,
                durationMs: durMs,
                isLocal: isLocal
            ))
        }

        // 3. Tier 1 + Tier 3: Zero-disk-read batch reconciliation via POST /api/upload/reconcile (500/batch)
        var uploadCandidates: [(BackupCandidate, String?)] = [] // (candidate, optional precomputed quickHash)
        var needQuickHashCandidates: [BackupCandidate] = []

        let batchSize = 500
        var processed = 0
        for start in stride(from: 0, to: pendingReconcile.count, by: batchSize) {
            let end = min(start + batchSize, pendingReconcile.count)
            let slice = Array(pendingReconcile[start..<end])
            processed = end
            reconcileStatusMessage = "正在零重传对账 (\(processed)/\(pendingReconcile.count))..."

            let reqItems = slice.map { c in
                ReconcileItem(
                    clientId: c.localId,
                    cloudId: c.cloudId,
                    filename: c.filename,
                    fileSize: c.fileSize > 0 ? c.fileSize : nil,
                    takenAtMs: c.takenAtMs,
                    width: c.width,
                    height: c.height,
                    durationMs: c.durationMs,
                    quickHash: nil,
                    isCloudStub: !c.isLocal
                )
            }

            do {
                let resp = try await client.reconcileSync(
                    ReconcileRequest(items: reqItems, looseTranscodeMatch: looseTranscodeMatch)
                )
                let byId = Dictionary(uniqueKeysWithValues: slice.map { ($0.localId, $0) })
                for dec in resp.results {
                    guard let cand = byId[dec.clientId] else { continue }
                    switch dec.action {
                    case .skip:
                        markSynced(cand.localId)
                        zeroTrafficSkipped += 1
                    case .needQuickHash:
                        needQuickHashCandidates.append(cand)
                    case .upload:
                        uploadCandidates.append((cand, nil))
                    }
                }
            } catch {
                // If server is older and doesn't support /api/upload/reconcile, fall back gracefully to direct queueing
                for cand in slice {
                    uploadCandidates.append((cand, nil))
                }
            }
        }

        // 4. Tier 2: Only for ambiguous `need_quick_hash` local assets, compute 128 KiB `quick_hash` and re-reconcile
        if !needQuickHashCandidates.isEmpty {
            reconcileStatusMessage = "正在计算 128KB 快速指纹 (\(needQuickHashCandidates.count) 项)..."
            var qhReqItems: [ReconcileItem] = []
            var qhMap: [String: (BackupCandidate, String?)] = [:]

            for cand in needQuickHashCandidates {
                guard cand.isLocal else {
                    uploadCandidates.append((cand, nil))
                    continue
                }
                let qh = await computeQuickHashForLocalResource(cand.resource, suggestedFilename: cand.filename)
                qhMap[cand.localId] = (cand, qh)
                qhReqItems.append(ReconcileItem(
                    clientId: cand.localId,
                    cloudId: cand.cloudId,
                    filename: cand.filename,
                    fileSize: cand.fileSize > 0 ? cand.fileSize : nil,
                    takenAtMs: cand.takenAtMs,
                    width: cand.width,
                    height: cand.height,
                    durationMs: cand.durationMs,
                    quickHash: qh,
                    isCloudStub: false
                ))
            }

            if !qhReqItems.isEmpty {
                for start in stride(from: 0, to: qhReqItems.count, by: batchSize) {
                    let end = min(start + batchSize, qhReqItems.count)
                    let slice = Array(qhReqItems[start..<end])
                    if let resp = try? await client.reconcileSync(
                        ReconcileRequest(items: slice, looseTranscodeMatch: looseTranscodeMatch)
                    ) {
                        for dec in resp.results {
                            guard let (cand, qh) = qhMap[dec.clientId] else { continue }
                            if dec.action == .skip {
                                markSynced(cand.localId)
                                zeroTrafficSkipped += 1
                            } else {
                                uploadCandidates.append((cand, qh))
                            }
                        }
                    } else {
                        for item in slice {
                            if let pair = qhMap[item.clientId] {
                                uploadCandidates.append(pair)
                            }
                        }
                    }
                }
            }
        }

        persistSyncedAssetIds()

        // 5. Enqueue ONLY genuinely new assets, respecting Scheme C original-only & iCloud policy!
        let targetAlbum = backupAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowCloud = (icloudPolicy == .downloadOriginal)
        var newQueuedCount = 0
        var skippedCloudCount = 0

        for (cand, precomputedQH) in uploadCandidates {
            if !cand.isLocal && !allowCloud {
                skippedCloudCount += 1
                continue
            }

            let item = LocalUploadItem(
                filename: cand.filename,
                totalBytes: cand.fileSize,
                fileURL: nil,
                phAssetLocalIdentifier: cand.localId,
                cloudAssetId: cand.cloudId,
                quickHash: precomputedQH,
                albumName: targetAlbum.isEmpty ? nil : targetAlbum,
                lastModifiedMs: cand.takenAtMs,
                allowICloudDownload: allowCloud
            )
            items.append(item)
            newQueuedCount += 1
        }

        lastScanSkippedCloudCount = skippedCloudCount
        lastScanZeroTrafficSkippedCount = zeroTrafficSkipped
        await refreshSyncState()

        var summaryParts: [String] = []
        if newQueuedCount > 0 {
            summaryParts.append("待上传新增原图 \(newQueuedCount) 项")
        }
        if zeroTrafficSkipped > 0 {
            summaryParts.append("0 流量秒跳已入库 \(zeroTrafficSkipped) 项")
        }
        if skippedCloudCount > 0 {
            summaryParts.append("跳过未下载 iCloud \(skippedCloudCount) 项")
        }

        if summaryParts.isEmpty {
            lastBackupSummary = "所有相册原图均已同步"
        } else {
            lastBackupSummary = summaryParts.joined(separator: " · ")
        }

        if newQueuedCount > 0 {
            pumpQueue()
        }
        return lastBackupSummary!
    }

    func resetSyncedHistory() {
        syncedAssetIds.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.syncedAssetsKey)
    }

    // MARK: - Queue Controls

    func togglePause() {
        isPaused.toggle()
        if !isPaused {
            pumpQueue()
        }
    }

    func retryFailed() {
        for item in items {
            if case .failed = item.status {
                item.status = .pending
                item.uploadedBytes = 0
            }
        }
        isPaused = false
        pumpQueue()
    }

    func clearFinished() {
        items.removeAll { $0.status.isFinished }
    }

    func refreshServerSessions() async {
        guard let client else { return }
        if let list = try? await client.listUploadSessions() {
            serverSessions = list
        }
    }

    func cancelServerSession(_ uploadId: String) async {
        guard let client else { return }
        try? await client.cancelUploadSession(uploadId: uploadId)
        await refreshServerSessions()
    }

    // MARK: - PhotoKit Helpers

    private func resolveCloudIdentifiers(for localIdentifiers: [String]) -> [String: String] {
        guard !localIdentifiers.isEmpty else { return [:] }
        var map: [String: String] = [:]
        let chunkSize = 500
        for start in stride(from: 0, to: localIdentifiers.count, by: chunkSize) {
            let slice = Array(localIdentifiers[start..<min(start + chunkSize, localIdentifiers.count)])
            let mappings = PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: slice)
            for (localId, result) in mappings {
                if case .success(let cloudIdentifier) = result {
                    map[localId] = cloudIdentifier.stringValue
                }
            }
        }
        return map
    }

    /// Selects the true original photo/video resource — never returns adjustment plists or thumbnails.
    private func selectPrimaryOriginalResource(for asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferredOrder: [PHAssetResourceType]
        if asset.mediaType == .video {
            preferredOrder = preferEditedVersion ? [.fullSizeVideo, .video] : [.video, .fullSizeVideo]
        } else {
            preferredOrder = preferEditedVersion
                ? [.fullSizePhoto, .photo, .alternatePhoto]
                : [.photo, .alternatePhoto, .fullSizePhoto]
        }
        for type in preferredOrder {
            if let match = resources.first(where: { $0.type == type }) {
                return match
            }
        }
        return nil
    }

    private func isResourceLocallyAvailable(_ resource: PHAssetResource) -> Bool {
        if let available = resource.value(forKey: "locallyAvailable") as? Bool {
            return available
        }
        return true
    }

    private func computeQuickHashForLocalResource(_ resource: PHAssetResource, suggestedFilename: String) async -> String? {
        let dest = stagingDirectory().appendingPathComponent("qh_\(UUID().uuidString)_\(suggestedFilename)")
        defer { try? FileManager.default.removeItem(at: dest) }

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: resource, toFile: dest, options: options) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
            return try LuminaQuickHash.compute(fileURL: dest)
        } catch {
            return nil
        }
    }

    private func markSynced(_ localId: String) {
        syncedAssetIds.insert(localId)
    }

    private func persistSyncedAssetIds() {
        UserDefaults.standard.set(Array(syncedAssetIds), forKey: Self.syncedAssetsKey)
    }

    // MARK: - Execution Engine

    private func pumpQueue() {
        guard !isPaused, client != nil else { return }
        while activeCount < maxConcurrentUploads {
            guard let next = items.first(where: { item in
                guard item.status == .pending else { return false }
                if item.allowICloudDownload && item.fileURL == nil && activeICloudDownloads >= maxConcurrentICloudDownloads {
                    return false
                }
                return true
            }) else { break }

            next.status = .uploading
            activeCount += 1
            Task { [weak self] in
                await self?.executeUpload(item: next)
            }
        }
    }

    private func executeUpload(item: LocalUploadItem) async {
        defer {
            activeCount = max(0, activeCount - 1)
            if activeCount == 0 && !items.contains(where: { $0.status == .pending }) {
                if sessionAddedCount > 0 {
                    let count = sessionAddedCount
                    sessionAddedCount = 0
                    onBatchCompleted?(count)
                }
                Task {
                    await refreshServerSessions()
                    await refreshSyncState()
                }
            }
            pumpQueue()
        }

        guard let client else {
            item.status = .failed("未连接到服务器")
            return
        }

        var tempExportURL: URL?
        defer {
            if let tempExportURL {
                try? FileManager.default.removeItem(at: tempExportURL)
            }
        }

        do {
            let sourceURL: URL
            if let existing = item.fileURL, FileManager.default.fileExists(atPath: existing.path) {
                sourceURL = existing
                tempExportURL = existing
            } else if let assetId = item.phAssetLocalIdentifier {
                let exported = try await exportPHAssetOriginalToTempFile(
                    item: item,
                    localIdentifier: assetId,
                    suggestedFilename: item.filename,
                    allowNetworkDownload: item.allowICloudDownload
                )
                sourceURL = exported
                tempExportURL = exported
                if let attrs = try? FileManager.default.attributesOfItem(atPath: exported.path),
                   let realSize = (attrs[.size] as? NSNumber)?.int64Value, realSize > 0 {
                    item.totalBytes = realSize
                }
            } else {
                throw LuminaAPIError.networkError("找不到待上传的源文件")
            }

            // Compute 128 KiB quick_hash (<0.5ms) so chunked uploads can instant-dedup & backfill cloud_asset_id
            if item.quickHash == nil {
                item.quickHash = try? LuminaQuickHash.compute(fileURL: sourceURL)
            }

            item.status = .uploading
            let response = try await client.uploadFile(
                fileURL: sourceURL,
                filename: item.filename,
                albumName: item.albumName,
                lastModifiedMs: item.lastModifiedMs,
                cloudAssetId: item.cloudAssetId,
                quickHash: item.quickHash,
                onProgress: { snapshot in
                    Task { @MainActor in
                        item.uploadedBytes = snapshot.uploadedBytes
                    }
                }
            )

            item.status = .completed(duplicate: response.duplicate)
            if !response.duplicate {
                sessionAddedCount += 1
            }

            if let assetId = item.phAssetLocalIdentifier {
                markSynced(assetId)
                persistSyncedAssetIds()
            }
        } catch AssetExportError.cloudOnlySkipped {
            item.status = .skippedCloudOnly
            lastScanSkippedCloudCount += 1
        } catch {
            item.status = .failed(error.localizedDescription)
        }
    }

    private func exportPHAssetOriginalToTempFile(
        item: LocalUploadItem,
        localIdentifier: String,
        suggestedFilename: String,
        allowNetworkDownload: Bool
    ) async throws -> URL {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        guard let asset = fetched.firstObject else {
            throw AssetExportError.assetNotFound
        }
        guard let resource = selectPrimaryOriginalResource(for: asset) else {
            throw AssetExportError.noOriginalResource
        }

        let isLocal = isResourceLocallyAvailable(resource)
        if !isLocal && !allowNetworkDownload {
            throw AssetExportError.cloudOnlySkipped
        }

        let needsCloudFetch = !isLocal && allowNetworkDownload
        if needsCloudFetch {
            activeICloudDownloads += 1
            item.status = .downloadingFromICloud(0.01)
        }
        defer {
            if needsCloudFetch {
                activeICloudDownloads = max(0, activeICloudDownloads - 1)
            }
        }

        let dest = stagingDirectory().appendingPathComponent("\(UUID().uuidString)_\(suggestedFilename)")
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = allowNetworkDownload
        if allowNetworkDownload {
            options.progressHandler = { progress in
                Task { @MainActor in
                    item.status = .downloadingFromICloud(progress)
                }
            }
        }

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: resource, toFile: dest, options: options) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
            return dest
        } catch {
            try? FileManager.default.removeItem(at: dest)
            let nsErr = error as NSError
            if !allowNetworkDownload && (nsErr.domain == PHPhotosErrorDomain || nsErr.code == 3164 || nsErr.code == 3303) {
                throw AssetExportError.cloudOnlySkipped
            }
            throw error
        }
    }

    private func stagingDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LuminaUploadStaging", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
