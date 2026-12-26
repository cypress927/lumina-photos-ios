import Foundation

public enum LuminaAPIError: LocalizedError, Sendable {
    case invalidURL(String)
    case lanAccessDisabled(String)
    case httpError(statusCode: Int, message: String)
    case decodingError(String)
    case networkError(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "无效的服务器地址: \(url)"
        case .lanAccessDisabled(let msg):
            return msg.isEmpty ? "局域网访问已关闭，请在主机 Lumina 控制台开启「允许局域网访问」。" : msg
        case .httpError(let code, let message):
            return message.isEmpty ? "服务器返回错误 (HTTP \(code))" : message
        case .decodingError(let detail):
            return "数据解析失败: \(detail)"
        case .networkError(let detail):
            return "网络连接失败: \(detail)"
        case .cancelled:
            return "请求已取消"
        }
    }
}

public struct UploadProgressSnapshot: Sendable {
    public let uploadedBytes: Int64
    public let totalBytes: Int64

    public var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(uploadedBytes) / Double(totalBytes)))
    }
}

/// Complete async/await client for the Lumina Photos REST & SSE API.
public final class LuminaAPIClient: Sendable {
    public let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public static let chunkSizeBytes: Int = 4 * 1024 * 1024 // 4 MiB chunks matching web client
    public static let directUploadLimitBytes: Int64 = 4 * 1024 * 1024

    public init(baseURL: URL, session: URLSession? = nil) {
        self.baseURL = baseURL
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 30
            cfg.timeoutIntervalForResource = 300
            cfg.waitsForConnectivity = false
            cfg.httpMaximumConnectionsPerHost = 8
            self.session = URLSession(configuration: cfg)
        }
        self.decoder = JSONDecoder()
        self.encoder = JSONEncoder()
    }

    // MARK: - Media URLs

    public func thumbURL(photoId: Int64) -> URL {
        apiURL("photos/\(photoId)/thumb")
    }

    public func previewURL(photoId: Int64) -> URL {
        apiURL("photos/\(photoId)/preview")
    }

    public func originalURL(photoId: Int64) -> URL {
        apiURL("photos/\(photoId)/original")
    }

    public func faceThumbURL(faceId: Int64) -> URL {
        apiURL("faces/\(faceId)/thumb")
    }

    public func videoFrameThumbURL(frameId: Int64) -> URL {
        apiURL("video-frames/\(frameId)/thumb")
    }

    public func eventsURL() -> URL {
        apiURL("events")
    }

    // MARK: - Timeline & Photos

    public func getBuckets(filter: BucketFilter = BucketFilter()) async throws -> [TimeBucket] {
        try await get("timeline/buckets", queryItems: filter.queryItems)
    }

    public func getBucketItems(month: String, filter: BucketFilter = BucketFilter()) async throws -> [TimelineItem] {
        let encoded = month.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? month
        return try await get("timeline/bucket/\(encoded)", queryItems: filter.queryItems)
    }

    public func getPhotoDetail(id: Int64) async throws -> PhotoDetail {
        try await get("photos/\(id)")
    }

    public func batchFavorite(ids: [Int64], favorite: Bool) async throws -> Int {
        struct Req: Encodable { let ids: [Int64]; let favorite: Bool }
        struct Resp: Decodable { let updated: Int }
        let resp: Resp = try await sendJSON(path: "photos/batch/favorite", method: "POST", body: Req(ids: ids, favorite: favorite))
        return resp.updated
    }

    public func batchSoftDelete(ids: [Int64]) async throws -> Int {
        struct Req: Encodable { let ids: [Int64] }
        struct Resp: Decodable { let deleted: Int }
        let resp: Resp = try await sendJSON(path: "photos/batch/delete", method: "POST", body: Req(ids: ids))
        return resp.deleted
    }

    public func batchRestore(ids: [Int64]) async throws -> Int {
        struct Req: Encodable { let ids: [Int64] }
        struct Resp: Decodable { let restored: Int }
        let resp: Resp = try await sendJSON(path: "photos/batch/restore", method: "POST", body: Req(ids: ids))
        return resp.restored
    }

    public func batchPermanentDelete(ids: [Int64]) async throws -> Int {
        struct Req: Encodable { let ids: [Int64] }
        struct Resp: Decodable { let removed: Int }
        let resp: Resp = try await sendJSON(path: "photos/batch/permanent-delete", method: "POST", body: Req(ids: ids))
        return resp.removed
    }

    public func batchUpdateMetadata(
        ids: [Int64],
        takenAtMs: Int64? = nil,
        gpsLat: Double? = nil,
        gpsLon: Double? = nil
    ) async throws -> Int {
        struct Req: Encodable {
            let ids: [Int64]
            let takenAt: Int64?
            let gpsLat: Double?
            let gpsLon: Double?
            enum CodingKeys: String, CodingKey {
                case ids
                case takenAt = "taken_at"
                case gpsLat = "gps_lat"
                case gpsLon = "gps_lon"
            }
        }
        struct Resp: Decodable { let updated: Int }
        let resp: Resp = try await sendJSON(
            path: "photos/batch/metadata",
            method: "POST",
            body: Req(ids: ids, takenAt: takenAtMs, gpsLat: gpsLat, gpsLon: gpsLon)
        )
        return resp.updated
    }

    public func batchAddTags(ids: [Int64], tags: [String]) async throws {
        struct Req: Encodable { let ids: [Int64]; let tags: [String] }
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await sendJSON(path: "photos/batch/tags", method: "POST", body: Req(ids: ids, tags: tags))
    }

    public func removeTag(photoId: Int64, tag: String) async throws {
        let encoded = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tag
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await request(path: "photos/\(photoId)/tags/\(encoded)", method: "DELETE")
    }

    public func downloadOriginalData(photoId: Int64) async throws -> (Data, String) {
        let url = originalURL(photoId: photoId)
        let (data, response) = try await performRaw(URLRequest(url: url))
        let mime = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
        return (data, mime)
    }

    public func downloadBatchZip(ids: [Int64]) async throws -> Data {
        struct Req: Encodable { let ids: [Int64] }
        var req = URLRequest(url: apiURL("photos/batch/download"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try encoder.encode(Req(ids: ids))
        let (data, _) = try await performRaw(req)
        return data
    }

    // MARK: - Search & Discovery

    public func search(_ payload: SearchRequest) async throws -> SearchResponse {
        try await sendJSON(path: "search", method: "POST", body: payload)
    }

    public func suggest(query: String) async throws -> [SuggestionItem] {
        try await get("search/suggest", queryItems: [URLQueryItem(name: "q", value: query)])
    }

    public func findSimilar(photoId: Int64, limit: Int = 48) async throws -> SimilarResponse {
        try await get("photos/\(photoId)/similar", queryItems: [URLQueryItem(name: "limit", value: String(limit))])
    }

    public func searchByImage(imageData: Data, filename: String = "query.jpg", mimeType: String = "image/jpeg") async throws -> SimilarResponse {
        let boundary = "LuminaBoundary-\(UUID().uuidString)"
        var req = URLRequest(url: apiURL("search/by-image"))
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = buildMultipartBody(
            boundary: boundary,
            fileField: "file",
            filename: filename,
            mimeType: mimeType,
            fileData: imageData,
            fields: [:]
        )
        return try await decodeResponse(for: req)
    }

    public func findDuplicates(threshold: Float = 0.93) async throws -> [DuplicateGroup] {
        try await get("search/duplicates", queryItems: [
            URLQueryItem(name: "threshold", value: String(format: "%.3f", threshold))
        ])
    }

    public func getMapClusters(zoom: Int, bbox: [Double]? = nil) async throws -> [MapCluster] {
        var items = [URLQueryItem(name: "zoom", value: String(zoom))]
        if let bbox, bbox.count == 4 {
            items.append(URLQueryItem(name: "min_lat", value: String(bbox[0])))
            items.append(URLQueryItem(name: "min_lon", value: String(bbox[1])))
            items.append(URLQueryItem(name: "max_lat", value: String(bbox[2])))
            items.append(URLQueryItem(name: "max_lon", value: String(bbox[3])))
        }
        return try await get("map/clusters", queryItems: items)
    }

    // MARK: - Organization (Albums, People, Tags, Trash)

    public func listAlbums() async throws -> [AlbumRecord] {
        try await get("albums")
    }

    public func createAlbum(
        name: String,
        description: String? = nil,
        isSmart: Bool = false,
        smartQuery: String? = nil,
        photoIds: [Int64] = []
    ) async throws -> Int64 {
        struct Req: Encodable {
            let name: String
            let description: String?
            let isSmart: Bool
            let smartQuery: String?
            let photoIds: [Int64]
            enum CodingKeys: String, CodingKey {
                case name, description
                case isSmart = "is_smart"
                case smartQuery = "smart_query"
                case photoIds = "photo_ids"
            }
        }
        struct Resp: Decodable { let id: Int64 }
        let resp: Resp = try await sendJSON(
            path: "albums",
            method: "POST",
            body: Req(name: name, description: description, isSmart: isSmart, smartQuery: smartQuery, photoIds: photoIds)
        )
        return resp.id
    }

    public func deleteAlbum(id: Int64) async throws {
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await request(path: "albums/\(id)", method: "DELETE")
    }

    public func addPhotosToAlbum(albumId: Int64, photoIds: [Int64]) async throws -> Int {
        struct Req: Encodable {
            let photoIds: [Int64]
            enum CodingKeys: String, CodingKey { case photoIds = "photo_ids" }
        }
        struct Resp: Decodable { let added: Int }
        let resp: Resp = try await sendJSON(path: "albums/\(albumId)/photos", method: "POST", body: Req(photoIds: photoIds))
        return resp.added
    }

    public func removePhotosFromAlbum(albumId: Int64, photoIds: [Int64]) async throws -> Int {
        struct Req: Encodable {
            let photoIds: [Int64]
            enum CodingKeys: String, CodingKey { case photoIds = "photo_ids" }
        }
        struct Resp: Decodable { let removed: Int }
        let resp: Resp = try await sendJSON(path: "albums/\(albumId)/photos", method: "DELETE", body: Req(photoIds: photoIds))
        return resp.removed
    }

    public func listTags() async throws -> [TagCount] {
        try await get("tags")
    }

    public func listPeople() async throws -> [PersonRecord] {
        try await get("people")
    }

    public func renamePerson(id: Int64, name: String) async throws {
        struct Req: Encodable { let name: String }
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await sendJSON(path: "people/\(id)", method: "PATCH", body: Req(name: name))
    }

    public func mergePeople(sourceId: Int64, targetId: Int64) async throws {
        struct Req: Encodable {
            let sourceId: Int64
            let targetId: Int64
            enum CodingKeys: String, CodingKey {
                case sourceId = "source_id"
                case targetId = "target_id"
            }
        }
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await sendJSON(path: "people/merge", method: "POST", body: Req(sourceId: sourceId, targetId: targetId))
    }

    public func emptyTrash() async throws -> Int {
        struct Resp: Decodable { let purged: Int }
        let resp: Resp = try await request(path: "trash/empty", method: "POST")
        return resp.purged
    }

    // MARK: - Upload, Sync Reconciliation & Resumable Chunked Ingestion

    public func getSyncState() async throws -> SyncStateResponse {
        try await get("sync/state")
    }

    public func listSyncCloudIds() async throws -> SyncCloudIdsResponse {
        try await get("sync/cloud-ids")
    }

    public func reconcileSync(_ req: ReconcileRequest) async throws -> ReconcileResponse {
        try await sendJSON(path: "upload/reconcile", method: "POST", body: req)
    }

    public func checkHashes(_ hashes: [String]) async throws -> [String: Int64] {
        struct Req: Encodable { let hashes: [String] }
        let resp: CheckHashesResponse = try await sendJSON(path: "upload/check", method: "POST", body: Req(hashes: hashes))
        return resp.existing
    }

    public func initUploadSession(_ req: InitUploadRequest) async throws -> InitUploadResponse {
        try await sendJSON(path: "upload/init", method: "POST", body: req)
    }

    public func listUploadSessions() async throws -> [UploadSessionInfo] {
        try await get("upload/sessions")
    }

    public func getUploadSession(uploadId: String) async throws -> UploadSessionInfo {
        let encoded = uploadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? uploadId
        return try await get("upload/session/\(encoded)")
    }

    public func cancelUploadSession(uploadId: String) async throws {
        let encoded = uploadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? uploadId
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await request(path: "upload/session/\(encoded)", method: "DELETE")
    }

    public func uploadChunk(uploadId: String, offset: UInt64, data: Data) async throws -> ChunkResponse {
        let encoded = uploadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? uploadId
        let url = apiURL("upload/chunk/\(encoded)", queryItems: [URLQueryItem(name: "offset", value: String(offset))])
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        return try await decodeResponse(for: req)
    }

    public func completeUploadSession(uploadId: String) async throws -> UploadCompleteResponse {
        let encoded = uploadId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? uploadId
        return try await request(path: "upload/complete/\(encoded)", method: "POST")
    }

    public func directUpload(
        data: Data,
        filename: String,
        mimeType: String = "application/octet-stream",
        albumName: String? = nil,
        albumId: Int64? = nil,
        lastModifiedMs: Int64? = nil,
        cloudAssetId: String? = nil
    ) async throws -> UploadCompleteResponse {
        let boundary = "LuminaUpload-\(UUID().uuidString)"
        var fields: [String: String] = [:]
        if let albumName, !albumName.isEmpty { fields["album_name"] = albumName }
        if let albumId { fields["album_id"] = String(albumId) }
        if let lastModifiedMs { fields["last_modified_ms"] = String(lastModifiedMs) }
        if let cloudAssetId, !cloudAssetId.isEmpty { fields["cloud_asset_id"] = cloudAssetId }

        var req = URLRequest(url: apiURL("upload/direct"))
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = buildMultipartBody(
            boundary: boundary,
            fileField: "file",
            filename: filename,
            mimeType: mimeType,
            fileData: data,
            fields: fields
        )
        return try await decodeResponse(for: req)
    }

    /// Smart uploader: uses single-request multipart for files <= 4 MiB, and byte-level resumable
    /// chunked streaming from disk for larger photos, RAWs, and 4K videos (with 128 KiB `quick_hash`
    /// zero-byte instant dedup and `cloud_asset_id` registration).
    public func uploadFile(
        fileURL: URL,
        filename: String,
        albumName: String? = nil,
        albumId: Int64? = nil,
        lastModifiedMs: Int64? = nil,
        cloudAssetId: String? = nil,
        quickHash: String? = nil,
        onProgress: (@Sendable (UploadProgressSnapshot) -> Void)? = nil
    ) async throws -> UploadCompleteResponse {
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let totalSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0

        if totalSize <= Self.directUploadLimitBytes {
            let data = try Data(contentsOf: fileURL)
            onProgress?(UploadProgressSnapshot(uploadedBytes: totalSize / 3, totalBytes: totalSize))
            let resp = try await directUpload(
                data: data,
                filename: filename,
                albumName: albumName,
                albumId: albumId,
                lastModifiedMs: lastModifiedMs,
                cloudAssetId: cloudAssetId
            )
            onProgress?(UploadProgressSnapshot(uploadedBytes: totalSize, totalBytes: totalSize))
            return resp
        }

        let resolvedQuickHash = quickHash ?? (try? LuminaQuickHash.compute(fileURL: fileURL))
        let initResp = try await initUploadSession(
            InitUploadRequest(
                filename: filename,
                blake3: nil,
                quickHash: resolvedQuickHash,
                cloudAssetId: cloudAssetId,
                totalSize: totalSize,
                albumName: albumName,
                albumId: albumId,
                lastModifiedMs: lastModifiedMs
            )
        )

        if initResp.duplicate, let existingId = initResp.photoId {
            onProgress?(UploadProgressSnapshot(uploadedBytes: totalSize, totalBytes: totalSize))
            return UploadCompleteResponse(
                photoId: existingId,
                duplicate: true,
                filename: filename,
                width: 0,
                height: 0,
                mediaType: "photo"
            )
        }

        guard let uploadId = initResp.uploadId else {
            throw LuminaAPIError.httpError(statusCode: 500, message: "服务器未返回上传会话 ID")
        }

        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var offset = UInt64(max(0, initResp.receivedBytes))
        let totalU64 = UInt64(max(0, totalSize))
        onProgress?(UploadProgressSnapshot(uploadedBytes: Int64(offset), totalBytes: totalSize))

        while offset < totalU64 {
            try Task.checkCancellation()
            try handle.seek(toOffset: offset)
            let chunkLen = Int(min(UInt64(Self.chunkSizeBytes), totalU64 - offset))
            guard let chunk = try handle.read(upToCount: chunkLen), !chunk.isEmpty else {
                break
            }
            let ack = try await uploadChunk(uploadId: uploadId, offset: offset, data: chunk)
            offset = ack.received
            onProgress?(UploadProgressSnapshot(uploadedBytes: Int64(offset), totalBytes: totalSize))
        }

        return try await completeUploadSession(uploadId: uploadId)
    }

    // MARK: - System & Pipeline

    public func getSystemStatus() async throws -> SystemStatusResponse {
        try await get("system/status")
    }

    public func setThrottle(mode: ThrottleMode) async throws -> PipelineStatus {
        struct Req: Encodable { let mode: ThrottleMode }
        return try await sendJSON(path: "system/throttle", method: "POST", body: Req(mode: mode))
    }

    public func reloadModels() async throws -> (models: ModelStatus, enqueuedJobs: Int) {
        struct Resp: Decodable {
            let models: ModelStatus
            let enqueuedJobs: Int
            enum CodingKeys: String, CodingKey {
                case models
                case enqueuedJobs = "enqueued_jobs"
            }
        }
        let resp: Resp = try await request(path: "system/reload-models", method: "POST")
        return (resp.models, resp.enqueuedJobs)
    }

    public func triggerReindex(target: String) async throws -> Int {
        struct Req: Encodable { let target: String }
        struct Resp: Decodable { let queued: Int }
        let resp: Resp = try await sendJSON(path: "system/reindex", method: "POST", body: Req(target: target))
        return resp.queued
    }

    public func updatePerf(
        clipBackend: String? = nil,
        clipBatchSize: Int? = nil,
        clipWorkers: Int? = nil,
        cpuWorkers: Int? = nil,
        intraThreads: Int? = nil,
        vectorThreads: Int? = nil
    ) async throws -> PerfProfile {
        struct Req: Encodable {
            let clipBackend: String?
            let clipBatchSize: Int?
            let clipWorkers: Int?
            let cpuWorkers: Int?
            let intraThreads: Int?
            let vectorThreads: Int?
            enum CodingKeys: String, CodingKey {
                case clipBackend = "clip_backend"
                case clipBatchSize = "clip_batch_size"
                case clipWorkers = "clip_workers"
                case cpuWorkers = "cpu_workers"
                case intraThreads = "intra_threads"
                case vectorThreads = "vector_threads"
            }
        }
        struct Resp: Decodable { let perf: PerfProfile }
        let resp: Resp = try await sendJSON(
            path: "system/perf",
            method: "POST",
            body: Req(
                clipBackend: clipBackend,
                clipBatchSize: clipBatchSize,
                clipWorkers: clipWorkers,
                cpuWorkers: cpuWorkers,
                intraThreads: intraThreads,
                vectorThreads: vectorThreads
            )
        )
        return resp.perf
    }

    public func resetPerf() async throws -> PerfProfile {
        struct Resp: Decodable { let perf: PerfProfile }
        let resp: Resp = try await request(path: "system/perf/reset", method: "POST")
        return resp.perf
    }

    public func runAutotune() async throws -> AutotuneReport {
        var req = URLRequest(url: apiURL("system/autotune"))
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        return try await decodeResponse(for: req)
    }

    public func updateNetwork(allowLan: Bool) async throws -> NetworkStatus {
        struct Req: Encodable {
            let allowLan: Bool
            enum CodingKeys: String, CodingKey { case allowLan = "allow_lan" }
        }
        return try await sendJSON(path: "system/network", method: "POST", body: Req(allowLan: allowLan))
    }

    // MARK: - Backup & Restore

    public func getBackupOverview() async throws -> BackupOverviewResponse {
        try await get("backup/overview")
    }

    public func createBackupTarget(_ input: BackupTargetInput) async throws -> BackupTargetRecord {
        try await sendJSON(path: "backup/targets", method: "POST", body: input)
    }

    public func updateBackupTarget(id: Int64, input: BackupTargetInput) async throws -> BackupTargetRecord {
        try await sendJSON(path: "backup/targets/\(id)", method: "PUT", body: input)
    }

    public func deleteBackupTarget(id: Int64) async throws {
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await request(path: "backup/targets/\(id)", method: "DELETE")
    }

    public func testBackupTargetInline(_ input: BackupTargetInput) async throws -> String {
        struct Resp: Decodable { let ok: Bool; let message: String }
        let resp: Resp = try await sendJSON(path: "backup/test", method: "POST", body: input)
        return resp.message
    }

    public func testBackupTarget(id: Int64) async throws -> String {
        struct Resp: Decodable { let ok: Bool; let message: String }
        let resp: Resp = try await request(path: "backup/targets/\(id)/test", method: "POST")
        return resp.message
    }

    public func triggerBackup(id: Int64, includeIndexes: Bool? = nil) async throws {
        struct Req: Encodable {
            let includeIndexes: Bool?
            enum CodingKeys: String, CodingKey { case includeIndexes = "include_indexes" }
        }
        struct Resp: Decodable { let started: Bool }
        let _: Resp = try await sendJSON(path: "backup/targets/\(id)/run", method: "POST", body: Req(includeIndexes: includeIndexes))
    }

    public func cancelBackupTask() async throws {
        struct Resp: Decodable { let ok: Bool }
        let _: Resp = try await request(path: "backup/cancel", method: "POST")
    }

    public func listBackupSnapshots(targetId: Int64) async throws -> [RemoteSnapshotSummary] {
        struct Resp: Decodable { let snapshots: [RemoteSnapshotSummary] }
        let resp: Resp = try await get("backup/targets/\(targetId)/snapshots")
        return resp.snapshots
    }

    public func diffBackupSnapshot(targetId: Int64, snapshotId: String) async throws -> SnapshotDiffPreview {
        let encoded = snapshotId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? snapshotId
        return try await get("backup/targets/\(targetId)/snapshots/\(encoded)/diff")
    }

    public func triggerRestore(
        targetId: Int64,
        snapshotId: String,
        mode: String = "missing_only",
        restoreIndexes: Bool = false
    ) async throws {
        struct Req: Encodable {
            let snapshotId: String
            let mode: String
            let restoreIndexes: Bool
            enum CodingKeys: String, CodingKey {
                case snapshotId = "snapshot_id"
                case mode
                case restoreIndexes = "restore_indexes"
            }
        }
        struct Resp: Decodable { let started: Bool }
        let _: Resp = try await sendJSON(
            path: "backup/targets/\(targetId)/restore",
            method: "POST",
            body: Req(snapshotId: snapshotId, mode: mode, restoreIndexes: restoreIndexes)
        )
    }

    public func pruneBackupSnapshots(targetId: Int64, keepCount: Int) async throws -> PruneResult {
        struct Req: Encodable {
            let keepCount: Int
            enum CodingKeys: String, CodingKey { case keepCount = "keep_count" }
        }
        return try await sendJSON(path: "backup/targets/\(targetId)/prune", method: "POST", body: Req(keepCount: keepCount))
    }

    // MARK: - SSE Event Stream

    public func streamEvents() -> AsyncThrowingStream<LuminaServerEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var req = URLRequest(url: eventsURL())
                req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                req.timeoutInterval = .infinity

                do {
                    let (bytes, response) = try await session.bytes(for: req)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        if http.statusCode == 403 {
                            throw LuminaAPIError.lanAccessDisabled("")
                        }
                        throw LuminaAPIError.httpError(statusCode: http.statusCode, message: "SSE 连接失败")
                    }
                    var parser = SSELineParser()
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if let raw = parser.feed(line: line),
                           let event = SSELineParser.decodeLuminaEvent(raw) {
                            continuation.yield(event)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - Internal HTTP Helpers

    private func apiURL(_ path: String, queryItems: [URLQueryItem] = []) -> URL {
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let full = baseURL.appendingPathComponent("api").appendingPathComponent(clean)
        guard !queryItems.isEmpty, var comps = URLComponents(url: full, resolvingAgainstBaseURL: false) else {
            return full
        }
        comps.queryItems = queryItems
        return comps.url ?? full
    }

    private func get<T: Decodable>(_ path: String, queryItems: [URLQueryItem] = []) async throws -> T {
        let req = URLRequest(url: apiURL(path, queryItems: queryItems))
        return try await decodeResponse(for: req)
    }

    private func request<T: Decodable>(path: String, method: String) async throws -> T {
        var req = URLRequest(url: apiURL(path))
        req.httpMethod = method
        return try await decodeResponse(for: req)
    }

    private func sendJSON<B: Encodable, T: Decodable>(path: String, method: String, body: B) async throws -> T {
        var req = URLRequest(url: apiURL(path))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try encoder.encode(body)
        return try await decodeResponse(for: req)
    }

    private func decodeResponse<T: Decodable>(for req: URLRequest) async throws -> T {
        let (data, _) = try await performRaw(req)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw LuminaAPIError.decodingError(error.localizedDescription)
        }
    }

    private func performRaw(_ req: URLRequest) async throws -> (Data, URLResponse) {
        do {
            let (data, response) = try await session.data(for: req)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if http.statusCode == 403 {
                    throw LuminaAPIError.lanAccessDisabled(text)
                }
                throw LuminaAPIError.httpError(statusCode: http.statusCode, message: text)
            }
            return (data, response)
        } catch let err as LuminaAPIError {
            throw err
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            throw LuminaAPIError.cancelled
        } catch {
            throw LuminaAPIError.networkError(error.localizedDescription)
        }
    }

    private func buildMultipartBody(
        boundary: String,
        fileField: String,
        filename: String,
        mimeType: String,
        fileData: Data,
        fields: [String: String]
    ) -> Data {
        var body = Data()
        for (k, v) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(v)\r\n".data(using: .utf8)!)
        }
        let safeFilename = filename.replacingOccurrences(of: "\"", with: "_")
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(safeFilename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        return body
    }
}
