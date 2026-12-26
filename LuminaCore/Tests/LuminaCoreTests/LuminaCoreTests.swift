import Foundation
import Testing
@testable import LuminaCore

@Suite("LuminaCore Tests")
struct LuminaCoreTests {
    @Test("Normalizes server URLs properly")
    func normalizeServerURL() {
        #expect(
            LuminaFormatters.normalizeServerURL("192.168.1.88:8088")?.absoluteString
            == "http://192.168.1.88:8088"
        )
        #expect(
            LuminaFormatters.normalizeServerURL("https://photos.example.com///")?.absoluteString
            == "https://photos.example.com"
        )
        #expect(LuminaFormatters.normalizeServerURL("   ") == nil)
        #expect(LuminaFormatters.normalizeServerURL("ftp://192.168.1.1") == nil)
    }

    @Test("Formats bytes, durations, and month labels")
    func formatters() {
        #expect(LuminaFormatters.formatBytes(0) == "0 B")
        #expect(LuminaFormatters.formatBytes(1536) == "1.5 KB")
        #expect(LuminaFormatters.formatBytes(1024 * 1024 * 256) == "256 MB")
        #expect(LuminaFormatters.formatDuration(ms: 65_000) == "1:05")
        #expect(LuminaFormatters.formatDuration(ms: 3_661_000) == "1:01:01")
        #expect(LuminaFormatters.formatMonthLabel("2025-07") == "2025 年 7 月")
    }

    @Test("Decodes PhotoDetail with tuple albums, faces, and video frames")
    func decodePhotoDetail() throws {
        let json = """
        {
          "id": 42,
          "blake3": "abcdef0123456789",
          "filename": "IMG_1024.MOV",
          "orig_path": "2025/07/abcdef_IMG_1024.MOV",
          "file_size": 12345678,
          "mime_type": "video/quicktime",
          "media_type": "video",
          "width": 1920,
          "height": 1080,
          "aspect_ratio": 1.777,
          "thumbhash": "1QcSHQRnh493V4dIh4eXh1h4kJUI",
          "taken_at": 1752500000000,
          "taken_month": "2025-07",
          "created_at": 1752500001000,
          "camera_make": "Apple",
          "camera_model": "iPhone 16 Pro",
          "lens_model": "iPhone 16 Pro back triple camera",
          "focal_length": 24.0,
          "aperture": 1.8,
          "shutter_speed": "1/120",
          "iso": 64,
          "gps_lat": 35.6895,
          "gps_lon": 139.6917,
          "country": "日本",
          "admin1": "东京",
          "city": "新宿",
          "location_name": "日本 东京 新宿",
          "ocr_text": "拉面 1200円",
          "dominant_color": "#223344",
          "duration_ms": 18500,
          "live_video_path": null,
          "is_favorite": true,
          "is_deleted": false,
          "deleted_at": null,
          "index_flags": 255,
          "tags": ["旅行", "东京"],
          "albums": [[3, "日本之行"], [7, "美食"]],
          "faces": [
            {
              "id": 9,
              "photo_id": 42,
              "person_id": 2,
              "person_name": "张三",
              "x": 0.2,
              "y": 0.1,
              "w": 0.3,
              "h": 0.4,
              "score": 0.98,
              "thumb_pack_id": 1,
              "thumb_offset": 0,
              "thumb_len": 4096
            }
          ],
          "video_frames": [
            {
              "id": 101,
              "photo_id": 42,
              "timestamp_ms": 6000,
              "ocr_text": "拉面",
              "thumb_pack_id": 1,
              "thumb_offset": 128,
              "thumb_len": 2048
            }
          ]
        }
        """
        let detail = try JSONDecoder().decode(PhotoDetail.self, from: Data(json.utf8))
        #expect(detail.id == 42)
        #expect(detail.isVideo == true)
        #expect(detail.albums.count == 2)
        #expect(detail.albums[0] == PhotoAlbumLink(id: 3, name: "日本之行"))
        #expect(detail.faces.first?.personName == "张三")
        #expect(detail.videoFrames.first?.timestampMs == 6000)
        #expect(detail.cameraSummary == "Apple iPhone 16 Pro")
        #expect(LuminaFormatters.formatExifLine(detail: detail) == "24mm · f/1.8 · 1/120s · ISO 64")
    }

    @Test("Decodes SearchResponse and tuple TagCount")
    func decodeSearchAndTags() throws {
        let searchJSON = """
        {
          "total": 1,
          "took_ms": 12,
          "semantic_used": true,
          "chips": [{"kind": "location", "label": "地点: 东京", "raw": "loc:东京"}],
          "items": [
            {
              "id": 42,
              "w": 1920,
              "h": 1080,
              "th": "1QcSHQRnh493V4dIh4eXh1h4kJUI",
              "ts": 1752500000000,
              "mt": "video",
              "fav": true,
              "dur": 18500,
              "col": "#223344",
              "loc": "东京",
              "has_thumb": true,
              "score": 0.89,
              "match_reasons": ["语义匹配", "视频文字 00:06"],
              "matched_timestamp_ms": 6000
            }
          ]
        }
        """
        let resp = try JSONDecoder().decode(SearchResponse.self, from: Data(searchJSON.utf8))
        #expect(resp.total == 1)
        #expect(resp.semanticUsed == true)
        #expect(resp.items.first?.matchedTimestampMs == 6000)
        #expect(resp.items.first?.timelineItem.id == 42)

        let tagsJSON = """
        [["旅行", 15], ["美食", 8]]
        """
        let tags = try JSONDecoder().decode([TagCount].self, from: Data(tagsJSON.utf8))
        #expect(tags == [TagCount(name: "旅行", count: 15), TagCount(name: "美食", count: 8)])
    }

    @Test("Decodes ThumbHash base64 to RGBA and CGImage")
    func thumbHashDecoding() {
        let b64 = "1QcSHQRnh493V4dIh4eXh1h4kJUI"
        let decoded = ThumbHashDecoder.decodeRGBA(base64: b64)
        #expect(decoded != nil)
        #expect((decoded?.width ?? 0) > 0)
        #expect((decoded?.height ?? 0) > 0)
        #expect(decoded?.rgba.count == (decoded?.width ?? 0) * (decoded?.height ?? 0) * 4)
        #expect(ThumbHashDecoder.decodeCGImage(base64: b64) != nil)
    }

    @Test("Parses SSE events including keep-alives and photo_added")
    func sseParser() {
        var parser = SSELineParser()
        #expect(parser.feed(line: ": ping") == nil)
        #expect(parser.feed(line: "event: photo_added") == nil)
        #expect(parser.feed(line: "data: {\"id\": 99, \"filename\": \"test.jpg\"}") == nil)
        let raw = parser.feed(line: "")
        #expect(raw == RawSSEEvent(event: "photo_added", data: "{\"id\": 99, \"filename\": \"test.jpg\"}"))

        if let raw, case .photoAdded(let ev) = SSELineParser.decodeLuminaEvent(raw) {
            #expect(ev.id == 99)
            #expect(ev.filename == "test.jpg")
        } else {
            Issue.record("Expected .photoAdded event")
        }
    }

    @Test("Builds expected API media and event URLs")
    func apiClientURLs() {
        let base = URL(string: "http://192.168.1.50:8088")!
        let client = LuminaAPIClient(baseURL: base)
        #expect(client.thumbURL(photoId: 7).absoluteString == "http://192.168.1.50:8088/api/photos/7/thumb")
        #expect(client.previewURL(photoId: 7).absoluteString == "http://192.168.1.50:8088/api/photos/7/preview")
        #expect(client.originalURL(photoId: 7).absoluteString == "http://192.168.1.50:8088/api/photos/7/original")
        #expect(client.faceThumbURL(faceId: 3).absoluteString == "http://192.168.1.50:8088/api/faces/3/thumb")
        #expect(client.videoFrameThumbURL(frameId: 12).absoluteString == "http://192.168.1.50:8088/api/video-frames/12/thumb")
        #expect(client.eventsURL().absoluteString == "http://192.168.1.50:8088/api/events")
    }

    @Test("Computes 128 KiB QuickHash identically for Data and FileHandle across size boundaries")
    func quickHashComputation() throws {
        // Test sizes: empty, <64KiB, between 64KiB and 128KiB, and >128KiB
        let sizes = [0, 123, 65_536, 90_000, 200_000]
        let tmpDir = FileManager.default.temporaryDirectory
        for sz in sizes {
            var bytes = [UInt8](repeating: 0, count: sz)
            for i in 0..<sz {
                bytes[i] = UInt8((i * 31 + 17) & 0xFF)
            }
            let data = Data(bytes)
            let url = tmpDir.appendingPathComponent("qh_test_\(sz).bin")
            try data.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }

            let hFile = try LuminaQuickHash.compute(fileURL: url)
            let hData = LuminaQuickHash.compute(data: data)
            #expect(hFile.count == 64)
            #expect(hFile == hData)
        }

        // Changing a byte strictly in the middle of a >128KiB file preserves quick_hash,
        // while changing a byte in head or tail changes it.
        var big = Data(repeating: 0xAB, count: 200_000)
        let h1 = LuminaQuickHash.compute(data: big)
        big[100_000] = 0xCD
        let h2 = LuminaQuickHash.compute(data: big)
        #expect(h1 == h2)
        big[10] = 0x01
        let h3 = LuminaQuickHash.compute(data: big)
        #expect(h1 != h3)
    }

    @Test("Decodes ReconcileResponse and SyncStateResponse")
    func decodeSyncReconcileModels() throws {
        let stateJSON = """
        {
          "total_photos": 12480,
          "latest_taken_at_ms": 1735200000000,
          "cloud_ids_count": 9800,
          "quick_hash_spec": "sha256(u64_le(file_size) || head_min_64KiB || tail_min_64KiB_remaining)"
        }
        """
        let state = try JSONDecoder().decode(SyncStateResponse.self, from: Data(stateJSON.utf8))
        #expect(state.totalPhotos == 12480)
        #expect(state.cloudIdsCount == 9800)

        let reconcileJSON = """
        {
          "results": [
            {"client_id": "a1", "action": "skip", "photo_id": 42, "match_by": "cloud_id"},
            {"client_id": "a2", "action": "need_quick_hash"},
            {"client_id": "a3", "action": "upload"}
          ],
          "summary": {"skip": 1, "need_quick_hash": 1, "upload": 1},
          "latest_taken_at_ms": 1735200000000,
          "total_library_photos": 12480
        }
        """
        let resp = try JSONDecoder().decode(ReconcileResponse.self, from: Data(reconcileJSON.utf8))
        #expect(resp.summary.skip == 1)
        #expect(resp.summary.needQuickHash == 1)
        #expect(resp.summary.upload == 1)
        #expect(resp.results[0].action == .skip)
        #expect(resp.results[0].matchBy == "cloud_id")
        #expect(resp.results[1].action == .needQuickHash)
        #expect(resp.results[2].action == .upload)
    }
}
