import LuminaCore
import MapKit
import SwiftUI

struct ExploreView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        List {
            Section("智能整理与发现") {
                NavigationLink {
                    AlbumsView()
                } label: {
                    exploreRow(
                        title: "相册与智能相册",
                        icon: "rectangle.stack.fill",
                        color: .blue,
                        count: session.systemStatus?.stats.totalAlbums
                    )
                }

                NavigationLink {
                    PeopleView()
                } label: {
                    exploreRow(
                        title: "人物面孔",
                        icon: "person.2.crop.square.stack.fill",
                        color: .purple,
                        count: session.systemStatus?.stats.totalPeople
                    )
                }

                NavigationLink {
                    PhotoMapView()
                } label: {
                    exploreRow(
                        title: "地图足迹",
                        icon: "map.fill",
                        color: .green,
                        count: nil
                    )
                }

                NavigationLink {
                    DuplicatesView()
                } label: {
                    exploreRow(
                        title: "相似与连拍清理",
                        icon: "square.on.square.dashed",
                        color: .orange,
                        count: nil
                    )
                }
            }

            Section("分类图库") {
                NavigationLink {
                    BucketTimelineView(title: "收藏夹", filter: BucketFilter(favorite: true))
                } label: {
                    exploreRow(
                        title: "收藏夹",
                        icon: "heart.fill",
                        color: .pink,
                        count: session.systemStatus?.stats.totalFavorites
                    )
                }

                NavigationLink {
                    BucketTimelineView(title: "视频", filter: BucketFilter(mediaType: "video"))
                } label: {
                    exploreRow(
                        title: "视频",
                        icon: "video.fill",
                        color: .indigo,
                        count: session.systemStatus?.stats.totalVideos
                    )
                }

                NavigationLink {
                    BucketTimelineView(title: "RAW 原片", filter: BucketFilter(mediaType: "raw"))
                } label: {
                    exploreRow(
                        title: "RAW 原片",
                        icon: "camera.aperture",
                        color: .teal,
                        count: session.systemStatus?.stats.totalRaws
                    )
                }

                NavigationLink {
                    BucketTimelineView(title: "回收站", filter: BucketFilter(trash: true), isTrash: true)
                } label: {
                    exploreRow(
                        title: "回收站",
                        icon: "trash.fill",
                        color: .red,
                        count: session.systemStatus?.stats.totalTrash
                    )
                }
            }
        }
        .navigationTitle("探索")
        .refreshable {
            await session.refreshSystemStatus()
        }
    }

    private func exploreRow(title: String, icon: String, color: Color, count: Int64?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 8))

            Text(title)
                .font(.body)

            Spacer()

            if let count {
                Text("\(count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Albums View

struct AlbumsView: View {
    @Environment(AppSession.self) private var session

    @State private var albums: [AlbumRecord] = []
    @State private var isLoading = false
    @State private var showCreateSheet = false
    @State private var albumToDelete: AlbumRecord?

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        ScrollView {
            if isLoading && albums.isEmpty {
                ProgressView("加载相册...").padding(.top, 80)
            } else if albums.isEmpty {
                ContentUnavailableView(
                    "暂无相册",
                    systemImage: "rectangle.stack",
                    description: Text("点击右上角 + 创建普通相册或基于搜索语法的智能相册")
                )
                .padding(.top, 80)
            } else {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(albums) { album in
                        if album.isSmart {
                            Button {
                                session.jumpToSearch(query: album.smartQuery ?? "")
                            } label: {
                                albumCard(album)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("删除相册", role: .destructive) { albumToDelete = album }
                            }
                        } else {
                            NavigationLink {
                                BucketTimelineView(
                                    title: album.name,
                                    filter: BucketFilter(albumId: album.id)
                                )
                            } label: {
                                albumCard(album)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("删除相册", role: .destructive) { albumToDelete = album }
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("相册")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showCreateSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .task { await loadAlbums() }
        .refreshable { await loadAlbums() }
        .sheet(isPresented: $showCreateSheet) {
            CreateAlbumSheet {
                Task { await loadAlbums() }
                session.notifyLibraryMutated()
            }
        }
        .confirmationDialog("删除相册「\(albumToDelete?.name ?? "")」？", isPresented: Binding(
            get: { albumToDelete != nil },
            set: { if !$0 { albumToDelete = nil } }
        ), titleVisibility: .visible) {
            Button("删除相册（不删照片）", role: .destructive) {
                if let target = albumToDelete {
                    Task {
                        try? await session.client?.deleteAlbum(id: target.id)
                        session.showToast("已删除相册")
                        await loadAlbums()
                        session.notifyLibraryMutated()
                    }
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func albumCard(_ album: AlbumRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                if let coverId = album.coverPhotoId {
                    LuminaAsyncImage(url: session.client?.thumbURL(photoId: coverId), thumbHash: nil, contentMode: .fill)
                        .frame(height: 150)
                        .frame(maxWidth: .infinity)
                        .clipped()
                } else {
                    ZStack {
                        LinearGradient(
                            colors: album.isSmart ? [.blue.opacity(0.35), .purple.opacity(0.4)] : [.gray.opacity(0.22), .gray.opacity(0.1)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Image(systemName: album.isSmart ? "sparkles" : "photo.stack")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                    }
                    .frame(height: 150)
                }

                if album.isSmart {
                    Label("智能", systemImage: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.purple.opacity(0.85), in: Capsule())
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            Text(album.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)

            Text(album.isSmart ? (album.smartQuery ?? "智能检索") : "\(album.photoCount) 项")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func loadAlbums() async {
        guard let client = session.client else { return }
        isLoading = true
        if let list = try? await client.listAlbums() {
            albums = list
        }
        isLoading = false
    }
}

private struct CreateAlbumSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let onCreated: () -> Void

    @State private var name = ""
    @State private var description = ""
    @State private var isSmart = false
    @State private var smartQuery = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("基本设置") {
                    TextField("相册名称", text: $name)
                    TextField("描述（可选）", text: $description)
                    Toggle("智能相册（按搜索条件自动聚合）", isOn: $isSmart)
                }

                if isSmart {
                    Section("智能查询语句") {
                        TextField("例如：东京 is:fav 或 ocr:发票", text: $smartQuery)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }
                }
            }
            .navigationTitle("新建相册")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        Task { await create() }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func create() async {
        guard let client = session.client else { return }
        do {
            _ = try await client.createAlbum(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                description: description.isEmpty ? nil : description,
                isSmart: isSmart,
                smartQuery: isSmart ? smartQuery : nil
            )
            session.showToast("已创建相册")
            onCreated()
            dismiss()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }
}

// MARK: - People View

struct PeopleView: View {
    @Environment(AppSession.self) private var session

    @State private var people: [PersonRecord] = []
    @State private var isLoading = false
    @State private var renamingPerson: PersonRecord?
    @State private var renameText = ""
    @State private var mergeSource: PersonRecord?

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        ScrollView {
            if isLoading && people.isEmpty {
                ProgressView("加载人物聚类...").padding(.top, 80)
            } else if people.isEmpty {
                ContentUnavailableView(
                    "暂无识别人物",
                    systemImage: "person.crop.circle.badge.questionmark",
                    description: Text("请确认 Lumina 服务端 models/face 目录已放置人脸识别 ONNX 模型并完成索引")
                )
                .padding(.top, 80)
            } else {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(people) { person in
                        NavigationLink {
                            BucketTimelineView(
                                title: person.displayName,
                                filter: BucketFilter(personId: person.id)
                            )
                        } label: {
                            VStack(spacing: 8) {
                                ZStack {
                                    if let faceId = person.coverFaceId {
                                        LuminaAsyncImage(
                                            url: session.client?.faceThumbURL(faceId: faceId),
                                            thumbHash: nil,
                                            contentMode: .fill
                                        )
                                    } else {
                                        Color.secondary.opacity(0.2)
                                        Image(systemName: "person.fill")
                                            .font(.title)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(width: 92, height: 92)
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 1))

                                Text(person.displayName)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)

                                Text("\(person.photoCount) 张")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                renamingPerson = person
                                renameText = person.name ?? ""
                            } label: {
                                Label("重命名", systemImage: "pencil")
                            }

                            Button {
                                mergeSource = person
                            } label: {
                                Label("合并到其他人物...", systemImage: "arrow.triangle.merge")
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("人物")
        .task { await loadPeople() }
        .refreshable { await loadPeople() }
        .alert("重命名人物", isPresented: Binding(
            get: { renamingPerson != nil },
            set: { if !$0 { renamingPerson = nil } }
        )) {
            TextField("输入姓名", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let p = renamingPerson {
                    Task {
                        try? await session.client?.renamePerson(id: p.id, name: renameText)
                        session.showToast("已更新人物名称")
                        await loadPeople()
                    }
                }
            }
        }
        .sheet(item: $mergeSource) { source in
            NavigationStack {
                List(people.filter { $0.id != source.id }) { target in
                    Button {
                        Task {
                            try? await session.client?.mergePeople(sourceId: source.id, targetId: target.id)
                            session.showToast("已合并到「\(target.displayName)」")
                            mergeSource = nil
                            await loadPeople()
                            session.notifyLibraryMutated()
                        }
                    } label: {
                        HStack(spacing: 12) {
                            if let fid = target.coverFaceId {
                                LuminaAsyncImage(url: session.client?.faceThumbURL(faceId: fid), thumbHash: nil, contentMode: .fill)
                                    .frame(width: 38, height: 38)
                                    .clipShape(Circle())
                            }
                            Text(target.displayName)
                            Spacer()
                            Text("\(target.photoCount) 张").foregroundStyle(.secondary)
                        }
                    }
                }
                .navigationTitle("将「\(source.displayName)」合并到")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { mergeSource = nil }
                    }
                }
            }
        }
    }

    private func loadPeople() async {
        guard let client = session.client else { return }
        isLoading = true
        if let list = try? await client.listPeople() {
            people = list
        }
        isLoading = false
    }
}

// MARK: - Native MapKit Photo Map View

struct PhotoMapView: View {
    @Environment(AppSession.self) private var session

    @State private var clusters: [MapCluster] = []
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var selectedClusterHits: [SearchHit] = []
    @State private var selectedClusterLabel: String = ""
    @State private var showClusterSheet = false
    @State private var lightboxSelection: LightboxSelection?

    var body: some View {
        ZStack(alignment: .bottom) {
            Map(position: $cameraPosition) {
                ForEach(clusters) { cluster in
                    Annotation(
                        cluster.label ?? "",
                        coordinate: CLLocationCoordinate2D(latitude: cluster.lat, longitude: cluster.lon)
                    ) {
                        Button {
                            Task { await openCluster(cluster) }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                LuminaAsyncImage(
                                    url: session.client?.thumbURL(photoId: cluster.samplePhotoId),
                                    thumbHash: nil,
                                    contentMode: .fill
                                )
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(.white, lineWidth: 2.5)
                                )
                                .shadow(radius: 4)

                                if cluster.count > 1 {
                                    Text("\(cluster.count)")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor, in: Capsule())
                                        .offset(x: 8, y: -8)
                                }
                            }
                        }
                    }
                }
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                let region = context.region
                let zoom = estimateZoom(latDelta: region.span.latitudeDelta)
                let minLat = region.center.latitude - region.span.latitudeDelta / 2
                let maxLat = region.center.latitude + region.span.latitudeDelta / 2
                let minLon = region.center.longitude - region.span.longitudeDelta / 2
                let maxLon = region.center.longitude + region.span.longitudeDelta / 2
                Task {
                    await loadClusters(zoom: zoom, bbox: [minLat, minLon, maxLat, maxLon])
                }
            }

            if clusters.isEmpty {
                Text("暂无带 GPS 定位的照片")
                    .font(.caption)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 16)
            }
        }
        .navigationTitle("地图足迹")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadClusters(zoom: 3, bbox: nil)
        }
        .sheet(isPresented: $showClusterSheet) {
            NavigationStack {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                        ForEach(Array(selectedClusterHits.enumerated()), id: \.element.id) { idx, hit in
                            PhotoGridCell(item: hit.timelineItem, thumbURL: session.client?.thumbURL(photoId: hit.id))
                                .onTapGesture {
                                    showClusterSheet = false
                                    lightboxSelection = LightboxSelection(
                                        items: selectedClusterHits.map(\.timelineItem),
                                        startIndex: idx
                                    )
                                }
                        }
                    }
                }
                .navigationTitle("\(selectedClusterLabel) (\(selectedClusterHits.count))")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("关闭") { showClusterSheet = false }
                    }
                }
            }
        }
        .fullScreenCover(item: $lightboxSelection) { sel in
            LightboxView(items: sel.items, startIndex: sel.startIndex, onMutated: {
                session.notifyLibraryMutated()
            })
        }
    }

    private func estimateZoom(latDelta: Double) -> Int {
        let z = Int(log2(360.0 / max(0.001, latDelta)))
        return max(1, min(14, z))
    }

    private func loadClusters(zoom: Int, bbox: [Double]?) async {
        guard let client = session.client else { return }
        if let list = try? await client.getMapClusters(zoom: zoom, bbox: bbox) {
            clusters = list
        }
    }

    private func openCluster(_ cluster: MapCluster) async {
        guard let client = session.client else { return }
        let pad = 0.25
        let bbox = [cluster.lat - pad, cluster.lon - pad, cluster.lat + pad, cluster.lon + pad]
        if let resp = try? await client.search(SearchRequest(q: "", limit: 200, bbox: bbox)) {
            selectedClusterHits = resp.items
            selectedClusterLabel = cluster.label ?? String(format: "%.2f, %.2f", cluster.lat, cluster.lon)
            showClusterSheet = true
        }
    }
}

// MARK: - Duplicates & Burst Cleanup View

struct DuplicatesView: View {
    @Environment(AppSession.self) private var session

    @State private var threshold: Double = 0.93
    @State private var groups: [DuplicateGroup] = []
    @State private var isLoading = false
    @State private var lightboxSelection: LightboxSelection?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("视觉相似度阈值")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(Int((threshold * 100).rounded()))%")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    Slider(value: $threshold, in: 0.80...0.99, step: 0.01) { editing in
                        if !editing {
                            Task { await loadDuplicates() }
                        }
                    }
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 14)

                if isLoading {
                    ProgressView("正在比对 256 维视觉特征...")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 50)
                } else if groups.isEmpty {
                    ContentUnavailableView(
                        "未发现相似或连拍照片",
                        systemImage: "checkmark.seal",
                        description: Text("你的图库很整洁，或者可适当调低上方阈值")
                    )
                    .padding(.top, 50)
                } else {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { gIdx, group in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("相似组 #\(gIdx + 1) · \(group.items.count) 张")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Button("仅保留第 1 张") {
                                    Task { await keepFirstOnly(group) }
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .tint(.red)
                                .controlSize(.small)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                                        VStack(alignment: .leading, spacing: 4) {
                                            PhotoGridCell(
                                                item: item,
                                                thumbURL: session.client?.thumbURL(photoId: item.id),
                                                badgeText: idx == 0 ? "推荐保留" : nil
                                            )
                                            .frame(width: 112, height: 112)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                            .onTapGesture {
                                                lightboxSelection = LightboxSelection(items: group.items, startIndex: idx)
                                            }
                                            Text("\(item.w)×\(item.h)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal, 14)
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle("相似与连拍清理")
        .task { await loadDuplicates() }
        .fullScreenCover(item: $lightboxSelection) { sel in
            LightboxView(items: sel.items, startIndex: sel.startIndex, onMutated: {
                session.notifyLibraryMutated()
                Task { await loadDuplicates() }
            })
        }
    }

    private func loadDuplicates() async {
        guard let client = session.client else { return }
        isLoading = true
        if let list = try? await client.findDuplicates(threshold: Float(threshold)) {
            groups = list
        }
        isLoading = false
    }

    private func keepFirstOnly(_ group: DuplicateGroup) async {
        guard let client = session.client, group.items.count >= 2 else { return }
        let removeIds = group.items.dropFirst().map(\.id)
        do {
            let n = try await client.batchSoftDelete(ids: removeIds)
            session.showToast("已将 \(n) 张冗余照片移入回收站")
            session.notifyLibraryMutated()
            await loadDuplicates()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }
}
