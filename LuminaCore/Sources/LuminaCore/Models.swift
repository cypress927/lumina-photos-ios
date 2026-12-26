import Foundation

// MARK: - Timeline & Photo Models

public struct TimeBucket: Codable, Hashable, Identifiable, Sendable {
    public let month: String
    public let count: Int64

    public var id: String { month }

    public init(month: String, count: Int64) {
        self.month = month
        self.count = count
    }
}

public struct TimelineItem: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let w: Int
    public let h: Int
    public let th: String?
    public let ts: Int64
    public let mt: String
    public let fav: Bool
    public let dur: Int64?
    public let col: String?
    public let loc: String?
    public let hasThumb: Bool

    public enum CodingKeys: String, CodingKey {
        case id, w, h, th, ts, mt, fav, dur, col, loc
        case hasThumb = "has_thumb"
    }

    public var isVideo: Bool { mt == "video" }
    public var isRaw: Bool { mt == "raw" }

    public var aspectRatio: Double {
        guard w > 0, h > 0 else { return 1.0 }
        return Double(w) / Double(h)
    }

    public var takenDate: Date {
        Date(timeIntervalSince1970: Double(ts) / 1000.0)
    }

    public init(
        id: Int64,
        w: Int,
        h: Int,
        th: String? = nil,
        ts: Int64,
        mt: String = "photo",
        fav: Bool = false,
        dur: Int64? = nil,
        col: String? = nil,
        loc: String? = nil,
        hasThumb: Bool = true
    ) {
        self.id = id
        self.w = w
        self.h = h
        self.th = th
        self.ts = ts
        self.mt = mt
        self.fav = fav
        self.dur = dur
        self.col = col
        self.loc = loc
        self.hasThumb = hasThumb
    }
}

public struct BucketFilter: Hashable, Sendable {
    public var favorite: Bool
    public var mediaType: String?
    public var trash: Bool
    public var albumId: Int64?
    public var personId: Int64?

    public init(
        favorite: Bool = false,
        mediaType: String? = nil,
        trash: Bool = false,
        albumId: Int64? = nil,
        personId: Int64? = nil
    ) {
        self.favorite = favorite
        self.mediaType = mediaType
        self.trash = trash
        self.albumId = albumId
        self.personId = personId
    }

    public var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if favorite { items.append(URLQueryItem(name: "favorite", value: "true")) }
        if let mediaType, !mediaType.isEmpty {
            items.append(URLQueryItem(name: "media_type", value: mediaType))
        }
        if trash { items.append(URLQueryItem(name: "trash", value: "true")) }
        if let albumId { items.append(URLQueryItem(name: "album_id", value: String(albumId))) }
        if let personId { items.append(URLQueryItem(name: "person_id", value: String(personId))) }
        return items
    }
}

public struct PhotoAlbumLink: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let name: String

    public init(id: Int64, name: String) {
        self.id = id
        self.name = name
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        self.id = try container.decode(Int64.self)
        self.name = try container.decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(id)
        try container.encode(name)
    }
}

public struct FaceRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let photoId: Int64
    public let personId: Int64?
    public let personName: String?
    public let x: Double
    public let y: Double
    public let w: Double
    public let h: Double
    public let score: Double
    public let thumbPackId: UInt32?
    public let thumbOffset: UInt64?
    public let thumbLen: UInt32?

    public enum CodingKeys: String, CodingKey {
        case id
        case photoId = "photo_id"
        case personId = "person_id"
        case personName = "person_name"
        case x, y, w, h, score
        case thumbPackId = "thumb_pack_id"
        case thumbOffset = "thumb_offset"
        case thumbLen = "thumb_len"
    }
}

public struct VideoFrameRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let photoId: Int64
    public let timestampMs: Int64
    public let ocrText: String?
    public let thumbPackId: UInt32?
    public let thumbOffset: UInt64?
    public let thumbLen: UInt32?

    public enum CodingKeys: String, CodingKey {
        case id
        case photoId = "photo_id"
        case timestampMs = "timestamp_ms"
        case ocrText = "ocr_text"
        case thumbPackId = "thumb_pack_id"
        case thumbOffset = "thumb_offset"
        case thumbLen = "thumb_len"
    }
}

public struct PhotoDetail: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let blake3: String
    public let filename: String
    public let origPath: String
    public let fileSize: Int64
    public let mimeType: String
    public let mediaType: String
    public let width: Int
    public let height: Int
    public let aspectRatio: Double
    public let thumbhash: String?
    public let takenAt: Int64
    public let takenMonth: String
    public let createdAt: Int64
    public let cameraMake: String?
    public let cameraModel: String?
    public let lensModel: String?
    public let focalLength: Double?
    public let aperture: Double?
    public let shutterSpeed: String?
    public let iso: Int?
    public let gpsLat: Double?
    public let gpsLon: Double?
    public let country: String?
    public let admin1: String?
    public let city: String?
    public let locationName: String?
    public let ocrText: String?
    public let dominantColor: String?
    public let durationMs: Int64?
    public let liveVideoPath: String?
    public let isFavorite: Bool
    public let isDeleted: Bool
    public let deletedAt: Int64?
    public let indexFlags: Int64
    public let tags: [String]
    public let albums: [PhotoAlbumLink]
    public let faces: [FaceRecord]
    public let videoFrames: [VideoFrameRecord]

    public enum CodingKeys: String, CodingKey {
        case id, blake3, filename
        case origPath = "orig_path"
        case fileSize = "file_size"
        case mimeType = "mime_type"
        case mediaType = "media_type"
        case width, height
        case aspectRatio = "aspect_ratio"
        case thumbhash
        case takenAt = "taken_at"
        case takenMonth = "taken_month"
        case createdAt = "created_at"
        case cameraMake = "camera_make"
        case cameraModel = "camera_model"
        case lensModel = "lens_model"
        case focalLength = "focal_length"
        case aperture
        case shutterSpeed = "shutter_speed"
        case iso
        case gpsLat = "gps_lat"
        case gpsLon = "gps_lon"
        case country, admin1, city
        case locationName = "location_name"
        case ocrText = "ocr_text"
        case dominantColor = "dominant_color"
        case durationMs = "duration_ms"
        case liveVideoPath = "live_video_path"
        case isFavorite = "is_favorite"
        case isDeleted = "is_deleted"
        case deletedAt = "deleted_at"
        case indexFlags = "index_flags"
        case tags, albums, faces
        case videoFrames = "video_frames"
    }

    public var isVideo: Bool { mediaType == "video" }

    public var cameraSummary: String? {
        let parts = [cameraMake, cameraModel]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        if parts.count == 2, parts[1].localizedCaseInsensitiveContains(parts[0]) {
            return parts[1]
        }
        return parts.joined(separator: " ")
    }
}

// MARK: - Search & Discovery Models

public struct SearchRequest: Codable, Sendable {
    public var q: String
    public var limit: Int?
    public var offset: Int?
    public var dateFrom: Int64?
    public var dateTo: Int64?
    public var mediaType: String?
    public var orientation: String?
    public var favoriteOnly: Bool?
    public var camera: String?
    public var lens: String?
    public var location: String?
    public var albumId: Int64?
    public var personIds: [Int64]?
    public var tags: [String]?
    public var bbox: [Double]?

    public enum CodingKeys: String, CodingKey {
        case q, limit, offset
        case dateFrom = "date_from"
        case dateTo = "date_to"
        case mediaType = "media_type"
        case orientation
        case favoriteOnly = "favorite_only"
        case camera, lens, location
        case albumId = "album_id"
        case personIds = "person_ids"
        case tags, bbox
    }

    public init(
        q: String = "",
        limit: Int? = 120,
        offset: Int? = 0,
        dateFrom: Int64? = nil,
        dateTo: Int64? = nil,
        mediaType: String? = nil,
        orientation: String? = nil,
        favoriteOnly: Bool? = nil,
        camera: String? = nil,
        lens: String? = nil,
        location: String? = nil,
        albumId: Int64? = nil,
        personIds: [Int64]? = nil,
        tags: [String]? = nil,
        bbox: [Double]? = nil
    ) {
        self.q = q
        self.limit = limit
        self.offset = offset
        self.dateFrom = dateFrom
        self.dateTo = dateTo
        self.mediaType = mediaType
        self.orientation = orientation
        self.favoriteOnly = favoriteOnly
        self.camera = camera
        self.lens = lens
        self.location = location
        self.albumId = albumId
        self.personIds = personIds
        self.tags = tags
        self.bbox = bbox
    }
}

public struct ParsedChip: Codable, Hashable, Identifiable, Sendable {
    public let kind: String
    public let label: String
    public let raw: String

    public var id: String { "\(kind):\(raw):\(label)" }
}

public struct SearchHit: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let w: Int
    public let h: Int
    public let th: String?
    public let ts: Int64
    public let mt: String
    public let fav: Bool
    public let dur: Int64?
    public let col: String?
    public let loc: String?
    public let hasThumb: Bool
    public let score: Float
    public let matchReasons: [String]
    public let matchedTimestampMs: Int64?

    public enum CodingKeys: String, CodingKey {
        case id, w, h, th, ts, mt, fav, dur, col, loc
        case hasThumb = "has_thumb"
        case score
        case matchReasons = "match_reasons"
        case matchedTimestampMs = "matched_timestamp_ms"
    }

    public var timelineItem: TimelineItem {
        TimelineItem(
            id: id,
            w: w,
            h: h,
            th: th,
            ts: ts,
            mt: mt,
            fav: fav,
            dur: dur,
            col: col,
            loc: loc,
            hasThumb: hasThumb
        )
    }
}

public struct SearchResponse: Codable, Sendable {
    public let total: Int
    public let tookMs: UInt64
    public let semanticUsed: Bool
    public let chips: [ParsedChip]
    public let items: [SearchHit]

    public enum CodingKeys: String, CodingKey {
        case total
        case tookMs = "took_ms"
        case semanticUsed = "semantic_used"
        case chips, items
    }
}

public struct SuggestionItem: Codable, Hashable, Identifiable, Sendable {
    public let kind: String
    public let label: String
    public let query: String
    public let count: Int64?
    public let avatarFaceId: Int64?

    public var id: String { "\(kind):\(query)" }

    public enum CodingKeys: String, CodingKey {
        case kind, label, query, count
        case avatarFaceId = "avatar_face_id"
    }
}

public struct SimilarResponse: Codable, Sendable {
    public let sourceEngine: String
    public let tookMs: UInt64
    public let items: [SearchHit]

    public enum CodingKeys: String, CodingKey {
        case sourceEngine = "source_engine"
        case tookMs = "took_ms"
        case items
    }
}

public struct DuplicateGroup: Codable, Hashable, Identifiable, Sendable {
    public let items: [TimelineItem]

    public var id: String {
        items.map { String($0.id) }.joined(separator: "-")
    }
}

public struct MapCluster: Codable, Hashable, Identifiable, Sendable {
    public let lat: Double
    public let lon: Double
    public let count: Int64
    public let samplePhotoId: Int64
    public let label: String?

    public var id: String { "\(samplePhotoId)_\(lat)_\(lon)" }

    public enum CodingKeys: String, CodingKey {
        case lat, lon, count
        case samplePhotoId = "sample_photo_id"
        case label
    }
}

// MARK: - Organization Models

public struct AlbumRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let name: String
    public let description: String?
    public let coverPhotoId: Int64?
    public let isSmart: Bool
    public let smartQuery: String?
    public let photoCount: Int64
    public let createdAt: Int64
    public let updatedAt: Int64

    public enum CodingKeys: String, CodingKey {
        case id, name, description
        case coverPhotoId = "cover_photo_id"
        case isSmart = "is_smart"
        case smartQuery = "smart_query"
        case photoCount = "photo_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct PersonRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let name: String?
    public let coverFaceId: Int64?
    public let faceCount: Int64
    public let photoCount: Int64
    public let hidden: Bool

    public var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        return "未命名人物 #\(id)"
    }

    public enum CodingKeys: String, CodingKey {
        case id, name
        case coverFaceId = "cover_face_id"
        case faceCount = "face_count"
        case photoCount = "photo_count"
        case hidden
    }
}

public struct TagCount: Codable, Hashable, Identifiable, Sendable {
    public let name: String
    public let count: Int64

    public var id: String { name }

    public init(name: String, count: Int64) {
        self.name = name
        self.count = count
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        self.name = try container.decode(String.self)
        self.count = try container.decode(Int64.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(name)
        try container.encode(count)
    }
}

// MARK: - Upload & Cross-Platform Sync Reconcile Models

public struct CheckHashesResponse: Codable, Sendable {
    public let existing: [String: Int64]
}

public struct SyncStateResponse: Codable, Hashable, Sendable {
    public let totalPhotos: Int64
    public let latestTakenAtMs: Int64?
    public let cloudIdsCount: Int64
    public let quickHashSpec: String

    public enum CodingKeys: String, CodingKey {
        case totalPhotos = "total_photos"
        case latestTakenAtMs = "latest_taken_at_ms"
        case cloudIdsCount = "cloud_ids_count"
        case quickHashSpec = "quick_hash_spec"
    }
}

public struct SyncCloudIdsResponse: Codable, Sendable {
    public let count: Int
    public let cloudIds: [String: Int64]

    public enum CodingKeys: String, CodingKey {
        case count
        case cloudIds = "cloud_ids"
    }
}

public struct ReconcileItem: Codable, Sendable {
    public let clientId: String
    public let cloudId: String?
    public let filename: String?
    public let fileSize: Int64?
    public let takenAtMs: Int64?
    public let width: Int?
    public let height: Int?
    public let durationMs: Int64?
    public let quickHash: String?
    public let blake3: String?
    public let isCloudStub: Bool

    public enum CodingKeys: String, CodingKey {
        case clientId = "client_id"
        case cloudId = "cloud_id"
        case filename
        case fileSize = "file_size"
        case takenAtMs = "taken_at_ms"
        case width, height
        case durationMs = "duration_ms"
        case quickHash = "quick_hash"
        case blake3
        case isCloudStub = "is_cloud_stub"
    }

    public init(
        clientId: String,
        cloudId: String? = nil,
        filename: String? = nil,
        fileSize: Int64? = nil,
        takenAtMs: Int64? = nil,
        width: Int? = nil,
        height: Int? = nil,
        durationMs: Int64? = nil,
        quickHash: String? = nil,
        blake3: String? = nil,
        isCloudStub: Bool = false
    ) {
        self.clientId = clientId
        self.cloudId = cloudId
        self.filename = filename
        self.fileSize = fileSize
        self.takenAtMs = takenAtMs
        self.width = width
        self.height = height
        self.durationMs = durationMs
        self.quickHash = quickHash
        self.blake3 = blake3
        self.isCloudStub = isCloudStub
    }
}

public struct ReconcileRequest: Codable, Sendable {
    public let items: [ReconcileItem]
    public let looseTranscodeMatch: Bool

    public enum CodingKeys: String, CodingKey {
        case items
        case looseTranscodeMatch = "loose_transcode_match"
    }

    public init(items: [ReconcileItem], looseTranscodeMatch: Bool = false) {
        self.items = items
        self.looseTranscodeMatch = looseTranscodeMatch
    }
}

public enum ReconcileAction: String, Codable, Sendable {
    case skip
    case needQuickHash = "need_quick_hash"
    case upload
}

public struct ReconcileDecision: Codable, Hashable, Sendable {
    public let clientId: String
    public let action: ReconcileAction
    public let photoId: Int64?
    public let matchBy: String?

    public enum CodingKeys: String, CodingKey {
        case clientId = "client_id"
        case action
        case photoId = "photo_id"
        case matchBy = "match_by"
    }
}

public struct ReconcileSummary: Codable, Hashable, Sendable {
    public let skip: Int
    public let needQuickHash: Int
    public let upload: Int

    public enum CodingKeys: String, CodingKey {
        case skip
        case needQuickHash = "need_quick_hash"
        case upload
    }
}

public struct ReconcileResponse: Codable, Sendable {
    public let results: [ReconcileDecision]
    public let summary: ReconcileSummary
    public let latestTakenAtMs: Int64?
    public let totalLibraryPhotos: Int64

    public enum CodingKeys: String, CodingKey {
        case results, summary
        case latestTakenAtMs = "latest_taken_at_ms"
        case totalLibraryPhotos = "total_library_photos"
    }
}

public struct InitUploadRequest: Codable, Sendable {
    public let filename: String
    public let blake3: String?
    public let quickHash: String?
    public let cloudAssetId: String?
    public let totalSize: Int64
    public let albumName: String?
    public let albumId: Int64?
    public let lastModifiedMs: Int64?

    public enum CodingKeys: String, CodingKey {
        case filename, blake3
        case quickHash = "quick_hash"
        case cloudAssetId = "cloud_asset_id"
        case totalSize = "total_size"
        case albumName = "album_name"
        case albumId = "album_id"
        case lastModifiedMs = "last_modified_ms"
    }

    public init(
        filename: String,
        blake3: String? = nil,
        quickHash: String? = nil,
        cloudAssetId: String? = nil,
        totalSize: Int64,
        albumName: String? = nil,
        albumId: Int64? = nil,
        lastModifiedMs: Int64? = nil
    ) {
        self.filename = filename
        self.blake3 = blake3
        self.quickHash = quickHash
        self.cloudAssetId = cloudAssetId
        self.totalSize = totalSize
        self.albumName = albumName
        self.albumId = albumId
        self.lastModifiedMs = lastModifiedMs
    }
}

public struct InitUploadResponse: Codable, Sendable {
    public let uploadId: String?
    public let duplicate: Bool
    public let resumed: Bool
    public let receivedBytes: Int64
    public let photoId: Int64?

    public enum CodingKeys: String, CodingKey {
        case uploadId = "upload_id"
        case duplicate, resumed
        case receivedBytes = "received_bytes"
        case photoId = "photo_id"
    }
}

public struct UploadSessionInfo: Codable, Hashable, Identifiable, Sendable {
    public let uploadId: String
    public let filename: String
    public let totalSize: Int64
    public let receivedBytes: Int64
    public let lastModifiedMs: Int64?
    public let createdAt: Int64

    public var id: String { uploadId }

    public var progress: Double {
        guard totalSize > 0 else { return 0 }
        return min(1.0, max(0.0, Double(receivedBytes) / Double(totalSize)))
    }

    public enum CodingKeys: String, CodingKey {
        case uploadId = "upload_id"
        case filename
        case totalSize = "total_size"
        case receivedBytes = "received_bytes"
        case lastModifiedMs = "last_modified_ms"
        case createdAt = "created_at"
    }
}

public struct ChunkResponse: Codable, Sendable {
    public let ok: Bool
    public let received: UInt64
}

public struct UploadCompleteResponse: Codable, Sendable {
    public let photoId: Int64
    public let duplicate: Bool
    public let filename: String
    public let width: Int
    public let height: Int
    public let mediaType: String

    public enum CodingKeys: String, CodingKey {
        case photoId = "photo_id"
        case duplicate, filename, width, height
        case mediaType = "media_type"
    }
}

// MARK: - System, Pipeline & Hardware Models

public enum ThrottleMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case silent
    case balanced
    case turbo
    case paused

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .silent: return "静默"
        case .balanced: return "均衡"
        case .turbo: return "全速"
        case .paused: return "暂停"
        }
    }

    public var subtitle: String {
        switch self {
        case .silent: return "低占用后台慢速索引"
        case .balanced: return "默认推荐平衡模式"
        case .turbo: return "满载硬件全速建库"
        case .paused: return "暂停 AI 后台任务"
        }
    }
}

public struct StageCount: Codable, Hashable, Identifiable, Sendable {
    public let stage: String
    public let pending: Int64
    public let running: Int64
    public let done: Int64
    public let failed: Int64

    public var id: String { stage }
}

public struct PipelineStatus: Codable, Hashable, Sendable {
    public let mode: ThrottleMode
    public let activeWorkers: UInt64
    public let maxWorkers: Int
    public let processedSession: UInt64
    public let ratePerSec: Double
    public let pendingJobs: Int64
    public let failedJobs: Int64
    public let stages: [StageCount]

    public var isBusy: Bool {
        pendingJobs > 0 || activeWorkers > 0
    }

    public enum CodingKeys: String, CodingKey {
        case mode
        case activeWorkers = "active_workers"
        case maxWorkers = "max_workers"
        case processedSession = "processed_session"
        case ratePerSec = "rate_per_sec"
        case pendingJobs = "pending_jobs"
        case failedJobs = "failed_jobs"
        case stages
    }
}

public struct LibraryStats: Codable, Hashable, Sendable {
    public let totalPhotos: Int64
    public let totalVideos: Int64
    public let totalRaws: Int64
    public let totalFavorites: Int64
    public let totalTrash: Int64
    public let totalBytes: Int64
    public let totalAlbums: Int64
    public let totalPeople: Int64
    public let totalFaces: Int64
    public let totalTags: Int64
    public let indexedClip: Int64
    public let indexedOcr: Int64
    public let indexedFace: Int64
    public let indexedVisual: Int64
    public let pendingJobs: Int64
    public let failedJobs: Int64

    public enum CodingKeys: String, CodingKey {
        case totalPhotos = "total_photos"
        case totalVideos = "total_videos"
        case totalRaws = "total_raws"
        case totalFavorites = "total_favorites"
        case totalTrash = "total_trash"
        case totalBytes = "total_bytes"
        case totalAlbums = "total_albums"
        case totalPeople = "total_people"
        case totalFaces = "total_faces"
        case totalTags = "total_tags"
        case indexedClip = "indexed_clip"
        case indexedOcr = "indexed_ocr"
        case indexedFace = "indexed_face"
        case indexedVisual = "indexed_visual"
        case pendingJobs = "pending_jobs"
        case failedJobs = "failed_jobs"
    }
}

public struct ModelStatus: Codable, Hashable, Sendable {
    public let onnxRuntimeLoaded: Bool
    public let onnxRuntimePath: String?
    public let executionProviders: [String]
    public let clipLoaded: Bool
    public let clipName: String?
    public let clipBackend: String?
    public let ocrLoaded: Bool
    public let faceLoaded: Bool
    public let visualEmbedLoaded: Bool
    public let ffmpegAvailable: Bool
    public let modelsDir: String
    public let notes: [String]

    public enum CodingKeys: String, CodingKey {
        case onnxRuntimeLoaded = "onnx_runtime_loaded"
        case onnxRuntimePath = "onnx_runtime_path"
        case executionProviders = "execution_providers"
        case clipLoaded = "clip_loaded"
        case clipName = "clip_name"
        case clipBackend = "clip_backend"
        case ocrLoaded = "ocr_loaded"
        case faceLoaded = "face_loaded"
        case visualEmbedLoaded = "visual_embed_loaded"
        case ffmpegAvailable = "ffmpeg_available"
        case modelsDir = "models_dir"
        case notes
    }
}

public struct StorageBreakdown: Codable, Hashable, Sendable {
    public let dataDir: String
    public let originalsBytes: Int64
    public let packsBytes: UInt64
    public let vectorsBytes: UInt64
    public let dbBytes: UInt64
    public let geoPlaces: Int
    public let cpuCores: Int

    public var totalLibraryBytes: Int64 {
        originalsBytes + Int64(packsBytes) + Int64(vectorsBytes) + Int64(dbBytes)
    }

    public enum CodingKeys: String, CodingKey {
        case dataDir = "data_dir"
        case originalsBytes = "originals_bytes"
        case packsBytes = "packs_bytes"
        case vectorsBytes = "vectors_bytes"
        case dbBytes = "db_bytes"
        case geoPlaces = "geo_places"
        case cpuCores = "cpu_cores"
    }
}

public struct HardwareInfo: Codable, Hashable, Sendable {
    public let machineId: String
    public let os: String
    public let cpuName: String
    public let logicalCores: Int
    public let totalRamMb: UInt64
    public let gpus: [String]
    public let directmlDllPresent: Bool

    public enum CodingKeys: String, CodingKey {
        case machineId = "machine_id"
        case os
        case cpuName = "cpu_name"
        case logicalCores = "logical_cores"
        case totalRamMb = "total_ram_mb"
        case gpus
        case directmlDllPresent = "directml_dll_present"
    }
}

public struct PerfProfile: Codable, Hashable, Sendable {
    public var source: String
    public var clipBackend: String
    public var clipBatchSize: Int
    public var clipWorkers: Int
    public var cpuWorkers: Int
    public var intraThreads: Int
    public var vectorThreads: Int
    public var measuredTps: Double?
    public var notes: String?

    public enum CodingKeys: String, CodingKey {
        case source
        case clipBackend = "clip_backend"
        case clipBatchSize = "clip_batch_size"
        case clipWorkers = "clip_workers"
        case cpuWorkers = "cpu_workers"
        case intraThreads = "intra_threads"
        case vectorThreads = "vector_threads"
        case measuredTps = "measured_tps"
        case notes
    }
}

public struct NetworkStatus: Codable, Hashable, Sendable {
    public let allowLan: Bool
    public let bindHost: String
    public let port: UInt16
    public let localUrl: String
    public let lanUrls: [String]
    public let cliPinnedHost: String?

    public enum CodingKeys: String, CodingKey {
        case allowLan = "allow_lan"
        case bindHost = "bind_host"
        case port
        case localUrl = "local_url"
        case lanUrls = "lan_urls"
        case cliPinnedHost = "cli_pinned_host"
    }
}

public struct SystemStatusResponse: Codable, Hashable, Sendable {
    public let stats: LibraryStats
    public let pipeline: PipelineStatus
    public let models: ModelStatus
    public let storage: StorageBreakdown
    public let hardware: HardwareInfo
    public let perf: PerfProfile
    public let network: NetworkStatus
}

public struct AutotuneCandidate: Codable, Hashable, Identifiable, Sendable {
    public let label: String
    public let clipBackend: String
    public let clipWorkers: Int
    public let cpuWorkers: Int
    public let intraThreads: Int
    public let clipBatchSize: Int
    public let tps: Double
    public let elapsedMs: UInt64
    public let ok: Bool
    public let error: String?

    public var id: String { "\(label)_\(clipBackend)_\(clipWorkers)_\(intraThreads)" }

    public enum CodingKeys: String, CodingKey {
        case label
        case clipBackend = "clip_backend"
        case clipWorkers = "clip_workers"
        case cpuWorkers = "cpu_workers"
        case intraThreads = "intra_threads"
        case clipBatchSize = "clip_batch_size"
        case tps
        case elapsedMs = "elapsed_ms"
        case ok, error
    }
}

public struct AutotuneReport: Codable, Sendable {
    public let hardware: HardwareInfo
    public let candidates: [AutotuneCandidate]
    public let vectorThreads: Int
    public let vector100kMs: Double
    public let selectedProfile: PerfProfile
    public let elapsedSec: Double

    public enum CodingKeys: String, CodingKey {
        case hardware, candidates
        case vectorThreads = "vector_threads"
        case vector100kMs = "vector_100k_ms"
        case selectedProfile = "selected_profile"
        case elapsedSec = "elapsed_sec"
    }
}

// MARK: - Backup & Restore Models

public struct BackupTargetRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let name: String
    public let kind: String
    public let remotePath: String
    public let ftpHost: String?
    public let ftpPort: Int
    public let ftpUser: String?
    public let hasPassword: Bool
    public let includeIndexes: Bool
    public let scheduleEnabled: Bool
    public let scheduleIntervalHours: Int64
    public let scheduleHour: Int
    public let retentionCount: Int
    public let lastBackupAt: Int64?
    public let lastStatus: String?
    public let lastSnapshotId: String?
    public let createdAt: Int64
    public let updatedAt: Int64

    public enum CodingKeys: String, CodingKey {
        case id, name, kind
        case remotePath = "remote_path"
        case ftpHost = "ftp_host"
        case ftpPort = "ftp_port"
        case ftpUser = "ftp_user"
        case hasPassword = "has_password"
        case includeIndexes = "include_indexes"
        case scheduleEnabled = "schedule_enabled"
        case scheduleIntervalHours = "schedule_interval_hours"
        case scheduleHour = "schedule_hour"
        case retentionCount = "retention_count"
        case lastBackupAt = "last_backup_at"
        case lastStatus = "last_status"
        case lastSnapshotId = "last_snapshot_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

public struct BackupTargetInput: Codable, Sendable {
    public var name: String
    public var kind: String
    public var remotePath: String
    public var ftpHost: String?
    public var ftpPort: Int?
    public var ftpUser: String?
    public var ftpPass: String?
    public var includeIndexes: Bool
    public var scheduleEnabled: Bool
    public var scheduleIntervalHours: Int64
    public var scheduleHour: Int
    public var retentionCount: Int

    public enum CodingKeys: String, CodingKey {
        case name, kind
        case remotePath = "remote_path"
        case ftpHost = "ftp_host"
        case ftpPort = "ftp_port"
        case ftpUser = "ftp_user"
        case ftpPass = "ftp_pass"
        case includeIndexes = "include_indexes"
        case scheduleEnabled = "schedule_enabled"
        case scheduleIntervalHours = "schedule_interval_hours"
        case scheduleHour = "schedule_hour"
        case retentionCount = "retention_count"
    }

    public init(
        name: String,
        kind: String = "local",
        remotePath: String,
        ftpHost: String? = nil,
        ftpPort: Int? = 21,
        ftpUser: String? = nil,
        ftpPass: String? = nil,
        includeIndexes: Bool = false,
        scheduleEnabled: Bool = false,
        scheduleIntervalHours: Int64 = 24,
        scheduleHour: Int = 3,
        retentionCount: Int = 5
    ) {
        self.name = name
        self.kind = kind
        self.remotePath = remotePath
        self.ftpHost = ftpHost
        self.ftpPort = ftpPort
        self.ftpUser = ftpUser
        self.ftpPass = ftpPass
        self.includeIndexes = includeIndexes
        self.scheduleEnabled = scheduleEnabled
        self.scheduleIntervalHours = scheduleIntervalHours
        self.scheduleHour = scheduleHour
        self.retentionCount = retentionCount
    }
}

public struct BackupRunRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: Int64
    public let targetId: Int64
    public let targetName: String
    public let kind: String
    public let snapshotId: String?
    public let status: String
    public let includeIndexes: Bool
    public let totalFiles: Int64
    public let transferredFiles: Int64
    public let transferredBytes: Int64
    public let skippedFiles: Int64
    public let message: String?
    public let startedAt: Int64
    public let finishedAt: Int64

    public enum CodingKeys: String, CodingKey {
        case id
        case targetId = "target_id"
        case targetName = "target_name"
        case kind
        case snapshotId = "snapshot_id"
        case status
        case includeIndexes = "include_indexes"
        case totalFiles = "total_files"
        case transferredFiles = "transferred_files"
        case transferredBytes = "transferred_bytes"
        case skippedFiles = "skipped_files"
        case message
        case startedAt = "started_at"
        case finishedAt = "finished_at"
    }
}

public struct BackupProgress: Codable, Hashable, Sendable {
    public let running: Bool
    public let kind: String
    public let targetId: Int64?
    public let targetName: String?
    public let snapshotId: String?
    public let phase: String
    public let totalFiles: Int
    public let doneFiles: Int
    public let skippedFiles: Int
    public let totalBytes: UInt64
    public let doneBytes: UInt64
    public let currentFile: String?
    public let speedBps: UInt64
    public let startedAt: Int64
    public let message: String?

    public var fractionCompleted: Double {
        if totalBytes > 0 {
            return min(1.0, Double(doneBytes) / Double(totalBytes))
        }
        if totalFiles > 0 {
            return min(1.0, Double(doneFiles) / Double(totalFiles))
        }
        return 0
    }

    public enum CodingKeys: String, CodingKey {
        case running, kind
        case targetId = "target_id"
        case targetName = "target_name"
        case snapshotId = "snapshot_id"
        case phase
        case totalFiles = "total_files"
        case doneFiles = "done_files"
        case skippedFiles = "skipped_files"
        case totalBytes = "total_bytes"
        case doneBytes = "done_bytes"
        case currentFile = "current_file"
        case speedBps = "speed_bps"
        case startedAt = "started_at"
        case message
    }
}

public struct BackupOverviewResponse: Codable, Sendable {
    public let targets: [BackupTargetRecord]
    public let runs: [BackupRunRecord]
    public let progress: BackupProgress
}

public struct RemoteSnapshotSummary: Codable, Hashable, Identifiable, Sendable {
    public let snapshotId: String
    public let createdAt: Int64
    public let totalPhotos: Int
    public let totalVideos: Int
    public let totalBytes: Int64
    public let uploadedNewFiles: Int
    public let uploadedNewBytes: Int64
    public let hasIndexes: Bool

    public var id: String { snapshotId }

    public enum CodingKeys: String, CodingKey {
        case snapshotId = "snapshot_id"
        case createdAt = "created_at"
        case totalPhotos = "total_photos"
        case totalVideos = "total_videos"
        case totalBytes = "total_bytes"
        case uploadedNewFiles = "uploaded_new_files"
        case uploadedNewBytes = "uploaded_new_bytes"
        case hasIndexes = "has_indexes"
    }
}

public struct SnapshotDiffPreview: Codable, Sendable {
    public let snapshotId: String
    public let createdAt: Int64
    public let totalPhotos: Int
    public let alreadyLocal: Int
    public let missingLocal: Int
    public let missingBytes: Int64
    public let hasIndexes: Bool
    public let sampleMissingFilenames: [String]

    public enum CodingKeys: String, CodingKey {
        case snapshotId = "snapshot_id"
        case createdAt = "created_at"
        case totalPhotos = "total_photos"
        case alreadyLocal = "already_local"
        case missingLocal = "missing_local"
        case missingBytes = "missing_bytes"
        case hasIndexes = "has_indexes"
        case sampleMissingFilenames = "sample_missing_filenames"
    }
}

public struct PruneResult: Codable, Sendable {
    public let removedSnapshots: [String]
    public let removedObjects: Int
    public let remainingSnapshots: Int

    public enum CodingKeys: String, CodingKey {
        case removedSnapshots = "removed_snapshots"
        case removedObjects = "removed_objects"
        case remainingSnapshots = "remaining_snapshots"
    }
}

// MARK: - SSE Event Model

public struct PhotoAddedEvent: Codable, Sendable {
    public let id: Int64
    public let filename: String
}

public enum LuminaServerEvent: Sendable {
    case pipeline(PipelineStatus)
    case photoAdded(PhotoAddedEvent)
    case backup(BackupProgress)
}
