import AVKit
import LuminaCore
import MapKit
import Photos
import SwiftUI
import UIKit

struct LightboxView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var items: [TimelineItem]
    @State private var currentIndex: Int
    let initialTimestampMs: Int64?
    let onMutated: () -> Void

    @State private var detailsCache: [Int64: PhotoDetail] = [:]
    @State private var showChrome = true
    @State private var showFacesOverlay = false
    @State private var showDetailSheet = false
    @State private var showAlbumSheet = false
    @State private var isSavingToPhotos = false
    @State private var shareFileURL: URL?
    @State private var showShareSheet = false
    @State private var requestedSeekMs: Int64?

    init(
        items: [TimelineItem],
        startIndex: Int,
        initialTimestampMs: Int64? = nil,
        onMutated: @escaping () -> Void
    ) {
        self._items = State(initialValue: items)
        self._currentIndex = State(initialValue: max(0, min(startIndex, max(0, items.count - 1))))
        self.initialTimestampMs = initialTimestampMs
        self.onMutated = onMutated
    }

    private var currentItem: TimelineItem? {
        guard items.indices.contains(currentIndex) else { return nil }
        return items[currentIndex]
    }

    private var currentDetail: PhotoDetail? {
        guard let item = currentItem else { return nil }
        return detailsCache[item.id]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if !items.isEmpty {
                TabView(selection: $currentIndex) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                        LightboxPage(
                            item: item,
                            detail: detailsCache[item.id],
                            client: session.client,
                            showFaces: showFacesOverlay,
                            seekToMs: idx == currentIndex ? (requestedSeekMs ?? (idx == currentIndex ? initialTimestampMs : nil)) : nil,
                            onTapToggleChrome: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showChrome.toggle()
                                }
                            }
                        )
                        .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
            }

            if showChrome {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    if let detail = currentDetail, detail.isVideo, !detail.videoFrames.isEmpty {
                        videoKeyframesStrip(frames: detail.videoFrames)
                    }
                    bottomBar
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(!showChrome)
        .task(id: currentIndex) {
            await loadDetailForCurrent()
        }
        .sheet(isPresented: $showDetailSheet) {
            if let item = currentItem {
                PhotoDetailSheet(
                    item: item,
                    detail: currentDetail,
                    onReloadDetail: { await loadDetailForCurrent(force: true) },
                    onFindSimilar: {
                        dismiss()
                        session.jumpToSimilar(photoId: item.id)
                    },
                    onSearchTag: { tag in
                        dismiss()
                        session.jumpToSearch(query: "tag:\(tag)")
                    },
                    onSeekVideo: { tsMs in
                        showDetailSheet = false
                        requestedSeekMs = tsMs
                    }
                )
            }
        }
        .sheet(isPresented: $showAlbumSheet) {
            if let item = currentItem {
                AlbumPickerSheet(photoIds: [item.id]) {
                    Task { await loadDetailForCurrent(force: true) }
                    onMutated()
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let shareFileURL {
                ActivityShareSheet(activityItems: [shareFileURL])
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(10)
                    .background(.black.opacity(0.45), in: Circle())
            }

            Spacer()

            if let item = currentItem {
                VStack(spacing: 2) {
                    Text(LuminaFormatters.formatDateTime(ms: item.ts))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    if let loc = item.loc, !loc.isEmpty {
                        Text(loc)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                    }
                }
            }

            Spacer()

            HStack(spacing: 8) {
                if let faces = currentDetail?.faces, !faces.isEmpty {
                    Button {
                        withAnimation { showFacesOverlay.toggle() }
                    } label: {
                        Image(systemName: showFacesOverlay ? "face.smiling.inverse" : "face.smiling")
                            .font(.subheadline)
                            .foregroundStyle(showFacesOverlay ? Color.accentColor : .white)
                            .padding(9)
                            .background(.black.opacity(0.45), in: Circle())
                    }
                }

                Button {
                    showDetailSheet = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(.black.opacity(0.45), in: Circle())
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(
            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom)
        )
    }

    private func videoKeyframesStrip(frames: [VideoFrameRecord]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(frames) { frame in
                    Button {
                        requestedSeekMs = frame.timestampMs
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            LuminaAsyncImage(
                                url: session.client?.videoFrameThumbURL(frameId: frame.id),
                                thumbHash: nil,
                                contentMode: .fill
                            )
                            .frame(width: 72, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                            Text(LuminaFormatters.formatDuration(ms: frame.timestampMs))
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(.black.opacity(0.75), in: Capsule())
                                .padding(3)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(.black.opacity(0.45))
    }

    private var bottomBar: some View {
        HStack {
            if let item = currentItem {
                let isFav = currentDetail?.isFavorite ?? item.fav

                Button {
                    Task { await toggleFavorite(item: item, next: !isFav) }
                } label: {
                    Image(systemName: isFav ? "heart.fill" : "heart")
                        .foregroundStyle(isFav ? .red : .white)
                }

                Spacer()

                Button {
                    showAlbumSheet = true
                } label: {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .foregroundStyle(.white)
                }

                Spacer()

                Button {
                    dismiss()
                    session.jumpToSimilar(photoId: item.id)
                } label: {
                    Image(systemName: "sparkles.rectangle.stack")
                        .foregroundStyle(.white)
                }

                Spacer()

                Button {
                    Task { await saveOriginalToPhotos(item: item) }
                } label: {
                    if isSavingToPhotos {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                            .foregroundStyle(.white)
                    }
                }
                .disabled(isSavingToPhotos)

                Spacer()

                Button {
                    Task { await shareOriginal(item: item) }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(.white)
                }

                Spacer()

                Button {
                    Task { await softDeleteCurrent(item: item) }
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
            }
        }
        .font(.title3)
        .padding(.horizontal, 26)
        .padding(.vertical, 14)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
        )
    }

    // MARK: - Actions

    private func loadDetailForCurrent(force: Bool = false) async {
        guard let item = currentItem, let client = session.client else { return }
        if !force && detailsCache[item.id] != nil { return }
        if let detail = try? await client.getPhotoDetail(id: item.id) {
            detailsCache[item.id] = detail
        }
    }

    private func toggleFavorite(item: TimelineItem, next: Bool) async {
        guard let client = session.client else { return }
        do {
            _ = try await client.batchFavorite(ids: [item.id], favorite: next)
            await loadDetailForCurrent(force: true)
            session.showToast(next ? "已加入收藏" : "已取消收藏")
            onMutated()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }

    private func softDeleteCurrent(item: TimelineItem) async {
        guard let client = session.client else { return }
        do {
            _ = try await client.batchSoftDelete(ids: [item.id])
            session.showToast("已移入回收站")
            onMutated()
            items.remove(at: currentIndex)
            if items.isEmpty {
                dismiss()
            } else {
                currentIndex = min(currentIndex, items.count - 1)
            }
        } catch {
            session.showToast(error.localizedDescription)
        }
    }

    private func saveOriginalToPhotos(item: TimelineItem) async {
        guard let client = session.client else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            session.showToast("请在设置中允许写入系统相册")
            return
        }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }
        do {
            let (data, _) = try await client.downloadOriginalData(photoId: item.id)
            let ext = (currentDetail?.filename as NSString?)?.pathExtension
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("lumina_save_\(item.id).\(ext?.isEmpty == false ? ext! : (item.isVideo ? "mp4" : "jpg"))")
            try data.write(to: temp, options: .atomic)
            defer { try? FileManager.default.removeItem(at: temp) }

            try await PHPhotoLibrary.shared().performChanges {
                if item.isVideo {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: temp)
                } else {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: temp)
                }
            }
            session.showToast("原文件已保存到系统相册")
        } catch {
            session.showToast("保存失败: \(error.localizedDescription)")
        }
    }

    private func shareOriginal(item: TimelineItem) async {
        guard let client = session.client else { return }
        do {
            let (data, _) = try await client.downloadOriginalData(photoId: item.id)
            let fname = currentDetail?.filename ?? "lumina_\(item.id).\(item.isVideo ? "mp4" : "jpg")"
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(fname)
            try data.write(to: temp, options: .atomic)
            shareFileURL = temp
            showShareSheet = true
        } catch {
            session.showToast("下载分享文件失败: \(error.localizedDescription)")
        }
    }
}

private struct LightboxPage: View {
    let item: TimelineItem
    let detail: PhotoDetail?
    let client: LuminaAPIClient?
    let showFaces: Bool
    let seekToMs: Int64?
    let onTapToggleChrome: () -> Void

    @State private var previewImage: UIImage?
    @State private var placeholderImage: UIImage?
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            if item.isVideo, let url = client?.originalURL(photoId: item.id) {
                VideoPlayer(player: player)
                    .onAppear {
                        if player == nil {
                            let avPlayer = AVPlayer(url: url)
                            player = avPlayer
                            if let seekToMs, seekToMs > 0 {
                                let target = CMTime(value: seekToMs, timescale: 1000)
                                avPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                            }
                            avPlayer.play()
                        }
                    }
                    .onChange(of: seekToMs) { _, newMs in
                        guard let newMs, let player else { return }
                        let target = CMTime(value: newMs, timescale: 1000)
                        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                        player.play()
                    }
                    .onDisappear {
                        player?.pause()
                        player = nil
                    }
            } else {
                ZoomableImageView(
                    image: previewImage ?? placeholderImage,
                    faces: showFaces ? (detail?.faces ?? []) : [],
                    onSingleTap: onTapToggleChrome
                )
                .task(id: item.id) {
                    if placeholderImage == nil {
                        placeholderImage = ImagePipeline.shared.thumbHashImage(for: item.th)
                    }
                    guard let client else { return }
                    if let cachedThumb = ImagePipeline.shared.cachedImage(for: client.thumbURL(photoId: item.id)),
                       previewImage == nil {
                        previewImage = cachedThumb
                    }
                    if let preview = await ImagePipeline.shared.loadImage(from: client.previewURL(photoId: item.id)) {
                        previewImage = preview
                    }
                }
            }
        }
    }
}

/// Smooth UIScrollView-backed zoomable photo view with double-tap zoom & optional face boxes.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage?
    let faces: [FaceRecord]
    let onSingleTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSingleTap: onSingleTap)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1.0
        scroll.maximumZoomScale = 5.0
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.backgroundColor = .clear
        scroll.bouncesZoom = true

        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            imageView.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            imageView.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor)
        ])

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scroll.addGestureRecognizer(singleTap)

        context.coordinator.scrollView = scroll
        context.coordinator.imageView = imageView
        return scroll
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.onSingleTap = onSingleTap
        if context.coordinator.imageView?.image !== image {
            context.coordinator.imageView?.image = image
        }
        context.coordinator.renderFaceOverlays(faces: faces)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: UIScrollView?
        weak var imageView: UIImageView?
        var onSingleTap: () -> Void
        private var faceLayers: [CALayer] = []

        init(onSingleTap: @escaping () -> Void) {
            self.onSingleTap = onSingleTap
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        @objc func handleSingleTap() {
            onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > 1.05 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(width: scrollView.bounds.width / 2.6, height: scrollView.bounds.height / 2.6)
                let origin = CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2)
                scrollView.zoom(to: CGRect(origin: origin, size: size), animated: true)
            }
        }

        func renderFaceOverlays(faces: [FaceRecord]) {
            faceLayers.forEach { $0.removeFromSuperlayer() }
            faceLayers.removeAll()
            guard !faces.isEmpty, let imageView, let img = imageView.image, imageView.bounds.width > 0 else { return }

            let viewSize = imageView.bounds.size
            let imgAspect = img.size.width / max(1, img.size.height)
            let viewAspect = viewSize.width / max(1, viewSize.height)
            let fittedRect: CGRect
            if imgAspect > viewAspect {
                let h = viewSize.width / imgAspect
                fittedRect = CGRect(x: 0, y: (viewSize.height - h) / 2, width: viewSize.width, height: h)
            } else {
                let w = viewSize.height * imgAspect
                fittedRect = CGRect(x: (viewSize.width - w) / 2, y: 0, width: w, height: viewSize.height)
            }

            for face in faces {
                let box = CALayer()
                box.frame = CGRect(
                    x: fittedRect.minX + face.x * fittedRect.width,
                    y: fittedRect.minY + face.y * fittedRect.height,
                    width: face.w * fittedRect.width,
                    height: face.h * fittedRect.height
                )
                box.borderColor = UIColor.systemBlue.cgColor
                box.borderWidth = 2
                box.cornerRadius = 6
                imageView.layer.addSublayer(box)
                faceLayers.append(box)
            }
        }
    }
}

// MARK: - Photo Detail Inspector Sheet

struct PhotoDetailSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let item: TimelineItem
    let detail: PhotoDetail?
    let onReloadDetail: () async -> Void
    let onFindSimilar: () -> Void
    let onSearchTag: (String) -> Void
    let onSeekVideo: (Int64) -> Void

    @State private var newTagText = ""

    var body: some View {
        NavigationStack {
            List {
                if let detail {
                    Section("基本信息") {
                        LabeledContent("文件名", value: detail.filename)
                        LabeledContent("拍摄时间", value: LuminaFormatters.formatDateTime(ms: detail.takenAt))
                        LabeledContent("分辨率", value: "\(detail.width) × \(detail.height)")
                        LabeledContent("文件大小", value: LuminaFormatters.formatBytes(detail.fileSize))
                        if let dur = detail.durationMs, dur > 0 {
                            LabeledContent("时长", value: LuminaFormatters.formatDuration(ms: dur))
                        }
                    }

                    if detail.cameraSummary != nil || detail.lensModel != nil || LuminaFormatters.formatExifLine(detail: detail) != nil {
                        Section("相机与拍摄参数") {
                            if let cam = detail.cameraSummary {
                                LabeledContent("相机", value: cam)
                            }
                            if let lens = detail.lensModel, !lens.isEmpty {
                                LabeledContent("镜头", value: lens)
                            }
                            if let exif = LuminaFormatters.formatExifLine(detail: detail) {
                                LabeledContent("曝光参数", value: exif)
                            }
                        }
                    }

                    if let lat = detail.gpsLat, let lon = detail.gpsLon {
                        Section("拍摄地点") {
                            if let locName = detail.locationName, !locName.isEmpty {
                                Text(locName).font(.subheadline)
                            }
                            let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                            Map(initialPosition: .region(MKCoordinateRegion(
                                center: coord,
                                span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
                            ))) {
                                Marker(detail.city ?? "拍摄地", coordinate: coord)
                            }
                            .frame(height: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                        }
                    }

                    if !detail.faces.isEmpty {
                        Section("识别人物 (\(detail.faces.count))") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(detail.faces) { face in
                                        VStack(spacing: 4) {
                                            LuminaAsyncImage(
                                                url: session.client?.faceThumbURL(faceId: face.id),
                                                thumbHash: nil,
                                                contentMode: .fill
                                            )
                                            .frame(width: 52, height: 52)
                                            .clipShape(Circle())

                                            Text(face.personName ?? "未命名")
                                                .font(.caption2)
                                                .lineLimit(1)
                                        }
                                        .frame(width: 60)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }

                    if !detail.videoFrames.isEmpty {
                        Section("视频关键帧时间轴 (\(detail.videoFrames.count))") {
                            ForEach(detail.videoFrames) { frame in
                                Button {
                                    onSeekVideo(frame.timestampMs)
                                } label: {
                                    HStack(spacing: 12) {
                                        LuminaAsyncImage(
                                            url: session.client?.videoFrameThumbURL(frameId: frame.id),
                                            thumbHash: nil,
                                            contentMode: .fill
                                        )
                                        .frame(width: 68, height: 42)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("▶ \(LuminaFormatters.formatDuration(ms: frame.timestampMs))")
                                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                            if let ocr = frame.ocrText, !ocr.isEmpty {
                                                Text(ocr)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(2)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Section("标签") {
                        if !detail.tags.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(detail.tags, id: \.self) { tag in
                                        HStack(spacing: 4) {
                                            Button("#\(tag)") {
                                                onSearchTag(tag)
                                            }
                                            .font(.caption.weight(.medium))

                                            Button {
                                                Task {
                                                    try? await session.client?.removeTag(photoId: detail.id, tag: tag)
                                                    await onReloadDetail()
                                                }
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }

                        HStack {
                            TextField("添加新标签", text: $newTagText)
                            Button("添加") {
                                Task {
                                    let t = newTagText.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !t.isEmpty else { return }
                                    try? await session.client?.batchAddTags(ids: [detail.id], tags: [t])
                                    newTagText = ""
                                    await onReloadDetail()
                                }
                            }
                            .disabled(newTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }

                    if !detail.albums.isEmpty {
                        Section("所属相册") {
                            ForEach(detail.albums) { album in
                                Label(album.name, systemImage: "rectangle.stack")
                            }
                        }
                    }

                    if let ocr = detail.ocrText, !ocr.isEmpty {
                        Section("图内文字 (OCR)") {
                            Text(ocr)
                                .font(.footnote)
                                .textSelection(.enabled)
                        }
                    }

                    Section {
                        Button {
                            onFindSimilar()
                        } label: {
                            Label("查找相似照片", systemImage: "sparkles.rectangle.stack")
                        }
                    }
                } else {
                    ProgressView("正在加载详细信息...")
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("照片详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
