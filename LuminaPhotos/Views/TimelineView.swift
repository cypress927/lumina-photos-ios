import LuminaCore
import PhotosUI
import SwiftUI

enum TimelineQuickFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case favorites = "收藏"
    case videos = "视频"
    case raw = "RAW"

    var id: String { rawValue }

    var bucketFilter: BucketFilter {
        switch self {
        case .all: return BucketFilter()
        case .favorites: return BucketFilter(favorite: true)
        case .videos: return BucketFilter(mediaType: "video")
        case .raw: return BucketFilter(mediaType: "raw")
        }
    }
}

struct LightboxSelection: Identifiable {
    let id = UUID()
    let items: [TimelineItem]
    let startIndex: Int
    let initialTimestampMs: Int64?

    init(items: [TimelineItem], startIndex: Int, initialTimestampMs: Int64? = nil) {
        self.items = items
        self.startIndex = startIndex
        self.initialTimestampMs = initialTimestampMs
    }
}

/// Top-level "照片" tab with quick filter pills, column density switcher, and quick upload button.
struct PhotosHomeView: View {
    @Environment(AppSession.self) private var session
    @State private var quickFilter: TimelineQuickFilter = .all
    @State private var pickedPhotos: [PhotosPickerItem] = []

    var body: some View {
        BucketTimelineView(
            title: "照片",
            filter: quickFilter.bucketFilter,
            headerContent: {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(TimelineQuickFilter.allCases) { f in
                            Button {
                                quickFilter = f
                            } label: {
                                Text(f.rawValue)
                                    .font(.subheadline.weight(quickFilter == f ? .semibold : .regular))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(
                                        quickFilter == f ? Color.accentColor : Color(.secondarySystemBackground),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(quickFilter == f ? .white : .primary)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            },
            extraToolbarItems: {
                PhotosPicker(
                    selection: $pickedPhotos,
                    maxSelectionCount: 50,
                    matching: .any(of: [.images, .videos]),
                    photoLibrary: .shared()
                ) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                }
            }
        )
        .onChange(of: pickedPhotos) { _, newValue in
            guard !newValue.isEmpty else { return }
            let batch = newValue
            pickedPhotos = []
            Task {
                await session.uploadManager.enqueuePickedPhotos(batch)
                session.showToast("已加入 \(batch.count) 项上传任务")
            }
        }
    }
}

/// Reusable bucket-lazy photo grid powering All Photos, Favorites, Videos, Albums, People, and Trash.
struct BucketTimelineView<Header: View, ExtraToolbar: View>: View {
    @Environment(AppSession.self) private var session

    let title: String
    let filter: BucketFilter
    let isTrash: Bool
    @ViewBuilder let headerContent: () -> Header
    @ViewBuilder let extraToolbarItems: () -> ExtraToolbar

    @State private var buckets: [TimeBucket] = []
    @State private var bucketItems: [String: [TimelineItem]] = [:]
    @State private var loadingMonths: Set<String> = []
    @State private var isLoadingBuckets = false
    @State private var errorMessage: String?

    @State private var columnCount: Int = 3
    @State private var isSelecting = false
    @State private var selectedIds: Set<Int64> = []
    @State private var lightboxSelection: LightboxSelection?

    // Batch action sheets
    @State private var showAddToAlbumSheet = false
    @State private var showAddTagsSheet = false
    @State private var showEditMetaSheet = false
    @State private var showConfirmEmptyTrash = false
    @State private var showConfirmPermanentDelete = false

    init(
        title: String,
        filter: BucketFilter,
        isTrash: Bool = false,
        @ViewBuilder headerContent: @escaping () -> Header = { EmptyView() },
        @ViewBuilder extraToolbarItems: @escaping () -> ExtraToolbar = { EmptyView() }
    ) {
        self.title = title
        self.filter = filter
        self.isTrash = isTrash || filter.trash
        self.headerContent = headerContent
        self.extraToolbarItems = extraToolbarItems
    }

    private var allLoadedItems: [TimelineItem] {
        buckets.flatMap { bucketItems[$0.month] ?? [] }
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: columnCount)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottom) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        headerContent()

                        if let pipeline = session.livePipeline, pipeline.isBusy {
                            pipelineMiniBanner(pipeline)
                        }

                        if isLoadingBuckets && buckets.isEmpty {
                            ProgressView("正在加载图库...")
                                .frame(maxWidth: .infinity)
                                .padding(.top, 80)
                        } else if let errorMessage, buckets.isEmpty {
                            ContentUnavailableView {
                                Label("加载失败", systemImage: "wifi.exclamationmark")
                            } description: {
                                Text(errorMessage)
                            } actions: {
                                Button("重试") { Task { await loadBuckets() } }
                                    .buttonStyle(.borderedProminent)
                            }
                            .padding(.top, 60)
                        } else if buckets.isEmpty {
                            ContentUnavailableView(
                                isTrash ? "回收站为空" : "暂无照片",
                                systemImage: isTrash ? "trash" : "photo.on.rectangle",
                                description: Text(isTrash ? "已删除的照片会暂存在这里" : "点击右上角 + 或前往「上传」导入照片")
                            )
                            .padding(.top, 80)
                        } else {
                            ForEach(buckets) { bucket in
                                Section {
                                    let items = bucketItems[bucket.month] ?? []
                                    if items.isEmpty {
                                        placeholderGrid(count: min(Int(bucket.count), columnCount * 3))
                                            .onAppear {
                                                Task { await loadMonthIfNeeded(bucket.month) }
                                            }
                                    } else {
                                        LazyVGrid(columns: gridColumns, spacing: 2) {
                                            ForEach(items) { item in
                                                PhotoGridCell(
                                                    item: item,
                                                    thumbURL: session.client?.thumbURL(photoId: item.id),
                                                    isSelecting: isSelecting,
                                                    isSelected: selectedIds.contains(item.id)
                                                )
                                                .onTapGesture {
                                                    handleTap(item)
                                                }
                                                .onLongPressGesture {
                                                    if !isSelecting {
                                                        isSelecting = true
                                                    }
                                                    selectedIds.insert(item.id)
                                                }
                                            }
                                        }
                                    }
                                } header: {
                                    monthSectionHeader(bucket)
                                }
                                .id(bucket.month)
                            }
                        }

                        Color.clear.frame(height: isSelecting ? 96 : 24)
                    }
                }
                .refreshable {
                    await loadBuckets(forceReload: true)
                }

                if isSelecting && !selectedIds.isEmpty {
                    batchActionBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !isSelecting {
                        if buckets.count > 1 {
                            Menu {
                                ForEach(buckets) { b in
                                    Button("\(LuminaFormatters.formatMonthLabel(b.month)) (\(b.count))") {
                                        withAnimation {
                                            proxy.scrollTo(b.month, anchor: .top)
                                        }
                                    }
                                }
                            } label: {
                                Image(systemName: "calendar")
                            }
                        }

                        Menu {
                            Picker("网格密度", selection: $columnCount) {
                                Text("3 列（大图）").tag(3)
                                Text("4 列（标准）").tag(4)
                                Text("5 列（紧凑）").tag(5)
                            }
                            if isTrash && !buckets.isEmpty {
                                Divider()
                                Button(role: .destructive) {
                                    showConfirmEmptyTrash = true
                                } label: {
                                    Label("清空回收站", systemImage: "trash.slash")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }

                        extraToolbarItems()
                    }

                    Button(isSelecting ? "完成" : "选择") {
                        withAnimation {
                            isSelecting.toggle()
                            if !isSelecting {
                                selectedIds.removeAll()
                            }
                        }
                    }
                }
            }
        }
        .task(id: "\(filter.hashValue)_\(session.libraryRevision)") {
            await loadBuckets(forceReload: true)
        }
        .fullScreenCover(item: $lightboxSelection) { sel in
            LightboxView(
                items: sel.items,
                startIndex: sel.startIndex,
                initialTimestampMs: sel.initialTimestampMs,
                onMutated: {
                    session.notifyLibraryMutated()
                    Task { await loadBuckets(forceReload: true) }
                }
            )
        }
        .sheet(isPresented: $showAddToAlbumSheet) {
            AlbumPickerSheet(photoIds: Array(selectedIds)) {
                clearSelectionAndReload()
            }
        }
        .sheet(isPresented: $showAddTagsSheet) {
            AddTagsSheet(photoIds: Array(selectedIds)) {
                clearSelectionAndReload()
            }
        }
        .sheet(isPresented: $showEditMetaSheet) {
            BatchMetadataSheet(photoIds: Array(selectedIds)) {
                clearSelectionAndReload()
            }
        }
        .confirmationDialog("彻底清空回收站？", isPresented: $showConfirmEmptyTrash, titleVisibility: .visible) {
            Button("永久删除全部", role: .destructive) {
                Task { await emptyTrash() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("磁盘上的原始文件也将被删除且无法恢复。")
        }
        .confirmationDialog("永久删除选中的 \(selectedIds.count) 项？", isPresented: $showConfirmPermanentDelete, titleVisibility: .visible) {
            Button("永久删除", role: .destructive) {
                Task { await runBatchPermanentDelete() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("原始文件将从服务器磁盘彻底移除，无法撤销。")
        }
    }

    private func pipelineMiniBanner(_ p: PipelineStatus) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("AI 索引中 · 剩余 \(p.pendingJobs) 项 (\(String(format: "%.1f", p.ratePerSec))/s)")
                .font(.caption.weight(.medium))
            Spacer()
            Button("查看") {
                session.selectedTab = .system
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.12))
    }

    private func monthSectionHeader(_ bucket: TimeBucket) -> some View {
        HStack {
            Text(LuminaFormatters.formatMonthLabel(bucket.month))
                .font(.subheadline.weight(.bold))
            Text("\(bucket.count) 项")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if isSelecting, let items = bucketItems[bucket.month], !items.isEmpty {
                let ids = Set(items.map(\.id))
                let allPicked = ids.isSubset(of: selectedIds)
                Button(allPicked ? "取消本月" : "全选本月") {
                    if allPicked {
                        selectedIds.subtract(ids)
                    } else {
                        selectedIds.formUnion(ids)
                    }
                }
                .font(.caption.weight(.semibold))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private func placeholderGrid(count: Int) -> some View {
        LazyVGrid(columns: gridColumns, spacing: 2) {
            ForEach(0..<max(1, count), id: \.self) { _ in
                Rectangle()
                    .fill(Color.secondary.opacity(0.12))
                    .aspectRatio(1, contentMode: .fill)
            }
        }
    }

    private var batchActionBar: some View {
        HStack(spacing: 16) {
            Text("已选 \(selectedIds.count)")
                .font(.subheadline.weight(.semibold))

            Spacer()

            if isTrash {
                Button {
                    Task { await runBatchRestore() }
                } label: {
                    Label("恢复", systemImage: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)

                Button(role: .destructive) {
                    showConfirmPermanentDelete = true
                } label: {
                    Image(systemName: "trash.slash")
                }
                .buttonStyle(.bordered)
            } else {
                Button {
                    Task { await runBatchFavorite(true) }
                } label: {
                    Image(systemName: "heart")
                }
                Button {
                    showAddToAlbumSheet = true
                } label: {
                    Image(systemName: "rectangle.stack.badge.plus")
                }
                Button {
                    showAddTagsSheet = true
                } label: {
                    Image(systemName: "tag")
                }
                Button {
                    showEditMetaSheet = true
                } label: {
                    Image(systemName: "calendar.badge.clock")
                }
                Button(role: .destructive) {
                    Task { await runBatchSoftDelete() }
                } label: {
                    Image(systemName: "trash")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    // MARK: - Actions & Data Loading

    private func handleTap(_ item: TimelineItem) {
        if isSelecting {
            if selectedIds.contains(item.id) {
                selectedIds.remove(item.id)
            } else {
                selectedIds.insert(item.id)
            }
            return
        }
        let all = allLoadedItems
        if let idx = all.firstIndex(where: { $0.id == item.id }) {
            lightboxSelection = LightboxSelection(items: all, startIndex: idx)
        }
    }

    private func loadBuckets(forceReload: Bool = false) async {
        guard let client = session.client else { return }
        isLoadingBuckets = true
        errorMessage = nil
        do {
            let list = try await client.getBuckets(filter: filter)
            buckets = list
            if forceReload {
                bucketItems.removeAll()
                loadingMonths.removeAll()
            }
            // Eagerly fetch first 2 buckets so top screen populates immediately
            for b in list.prefix(2) {
                await loadMonthIfNeeded(b.month)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoadingBuckets = false
    }

    private func loadMonthIfNeeded(_ month: String) async {
        guard let client = session.client else { return }
        guard bucketItems[month] == nil, !loadingMonths.contains(month) else { return }
        loadingMonths.insert(month)
        defer { loadingMonths.remove(month) }
        if let items = try? await client.getBucketItems(month: month, filter: filter) {
            bucketItems[month] = items
        }
    }

    private func clearSelectionAndReload() {
        selectedIds.removeAll()
        isSelecting = false
        session.notifyLibraryMutated()
        Task { await loadBuckets(forceReload: true) }
    }

    private func runBatchFavorite(_ fav: Bool) async {
        guard let client = session.client else { return }
        do {
            let n = try await client.batchFavorite(ids: Array(selectedIds), favorite: fav)
            session.showToast(fav ? "已收藏 \(n) 项" : "已取消收藏 \(n) 项")
            clearSelectionAndReload()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }

    private func runBatchSoftDelete() async {
        guard let client = session.client else { return }
        do {
            let n = try await client.batchSoftDelete(ids: Array(selectedIds))
            session.showToast("已移入回收站 \(n) 项")
            clearSelectionAndReload()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }

    private func runBatchRestore() async {
        guard let client = session.client else { return }
        do {
            let n = try await client.batchRestore(ids: Array(selectedIds))
            session.showToast("已恢复 \(n) 项")
            clearSelectionAndReload()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }

    private func runBatchPermanentDelete() async {
        guard let client = session.client else { return }
        do {
            let n = try await client.batchPermanentDelete(ids: Array(selectedIds))
            session.showToast("已永久删除 \(n) 项")
            clearSelectionAndReload()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }

    private func emptyTrash() async {
        guard let client = session.client else { return }
        do {
            let n = try await client.emptyTrash()
            session.showToast("已清空回收站 (\(n) 项)")
            clearSelectionAndReload()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }
}

struct PhotoGridCell: View {
    let item: TimelineItem
    let thumbURL: URL?
    var isSelecting: Bool = false
    var isSelected: Bool = false
    var badgeText: String? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomTrailing) {
                LuminaAsyncImage(url: item.hasThumb ? thumbURL : nil, thumbHash: item.th, contentMode: .fill)
                    .frame(width: geo.size.width, height: geo.size.width)
                    .clipped()

                // Video duration / matched timestamp badge
                if let badgeText, !badgeText.isEmpty {
                    Text(badgeText)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.72), in: Capsule())
                        .padding(4)
                } else if item.isVideo {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 8))
                        Text(LuminaFormatters.formatDuration(ms: item.dur))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.65), in: Capsule())
                    .padding(4)
                } else if item.isRaw {
                    Text("RAW")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                        .padding(4)
                }

                // Favorite heart
                if item.fav {
                    VStack {
                        Spacer()
                        HStack {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.6), radius: 2)
                                .padding(5)
                            Spacer()
                        }
                    }
                }

                // Multi-select indicator
                if isSelecting {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(isSelected ? Color.accentColor : .white)
                                .background(
                                    Circle().fill(isSelected ? .white : .black.opacity(0.35))
                                )
                                .padding(5)
                        }
                        Spacer()
                    }
                }
            }
            .overlay {
                if isSelected {
                    Rectangle()
                        .stroke(Color.accentColor, lineWidth: 3)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - Batch Action Helper Sheets

struct AlbumPickerSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let photoIds: [Int64]
    let onDone: () -> Void

    @State private var albums: [AlbumRecord] = []
    @State private var newAlbumName: String = ""
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            List {
                Section("新建相册并加入") {
                    HStack {
                        TextField("输入新相册名称", text: $newAlbumName)
                        Button("创建") {
                            Task { await createAndAdd() }
                        }
                        .disabled(newAlbumName.trimmingCharacters(in: .whitespaces).isEmpty || isSubmitting)
                    }
                }

                Section("添加到现有相册") {
                    let regularAlbums = albums.filter { !$0.isSmart }
                    if regularAlbums.isEmpty {
                        Text("暂无普通相册").foregroundStyle(.secondary)
                    } else {
                        ForEach(regularAlbums) { album in
                            Button {
                                Task { await addToAlbum(album) }
                            } label: {
                                HStack {
                                    Text(album.name)
                                    Spacer()
                                    Text("\(album.photoCount) 张")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("加入相册 (\(photoIds.count) 项)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                if let list = try? await session.client?.listAlbums() {
                    albums = list
                }
            }
        }
    }

    private func createAndAdd() async {
        guard let client = session.client else { return }
        let name = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            _ = try await client.createAlbum(name: name, photoIds: photoIds)
            session.showToast("已创建相册「\(name)」并加入 \(photoIds.count) 项")
            onDone()
            dismiss()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }

    private func addToAlbum(_ album: AlbumRecord) async {
        guard let client = session.client else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let n = try await client.addPhotosToAlbum(albumId: album.id, photoIds: photoIds)
            session.showToast("已加入「\(album.name)」(\(n) 项)")
            onDone()
            dismiss()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }
}

struct AddTagsSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let photoIds: [Int64]
    let onDone: () -> Void

    @State private var tagsInput: String = ""
    @State private var existingTags: [TagCount] = []

    var body: some View {
        NavigationStack {
            Form {
                Section("输入标签（逗号或空格分隔）") {
                    TextField("例如：旅行 美食 东京", text: $tagsInput)
                }

                if !existingTags.isEmpty {
                    Section("常用标签") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(existingTags.prefix(20)) { tag in
                                    Button("#\(tag.name)") {
                                        if tagsInput.isEmpty {
                                            tagsInput = tag.name
                                        } else {
                                            tagsInput += " \(tag.name)"
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("添加标签 (\(photoIds.count) 项)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task { await submit() }
                    }
                    .disabled(parsedTags.isEmpty)
                }
            }
            .task {
                if let list = try? await session.client?.listTags() {
                    existingTags = list
                }
            }
        }
    }

    private var parsedTags: [String] {
        tagsInput
            .components(separatedBy: CharacterSet(charactersIn: ",， "))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func submit() async {
        guard let client = session.client, !parsedTags.isEmpty else { return }
        do {
            try await client.batchAddTags(ids: photoIds, tags: parsedTags)
            session.showToast("已添加标签")
            onDone()
            dismiss()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }
}

struct BatchMetadataSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    let photoIds: [Int64]
    let onDone: () -> Void

    @State private var updateDate = false
    @State private var date = Date()
    @State private var updateGPS = false
    @State private var latText = ""
    @State private var lonText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("拍摄时间") {
                    Toggle("修改拍摄时间", isOn: $updateDate)
                    if updateDate {
                        DatePicker("新时间", selection: $date)
                    }
                }

                Section("GPS 地理坐标") {
                    Toggle("修改 GPS 位置", isOn: $updateGPS)
                    if updateGPS {
                        TextField("纬度 (例如 35.6895)", text: $latText)
                            .keyboardType(.decimalPad)
                        TextField("经度 (例如 139.6917)", text: $lonText)
                            .keyboardType(.decimalPad)
                    }
                }
            }
            .navigationTitle("批量编辑信息 (\(photoIds.count) 项)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        Task { await submit() }
                    }
                    .disabled(!updateDate && !updateGPS)
                }
            }
        }
    }

    private func submit() async {
        guard let client = session.client else { return }
        let tsMs: Int64? = updateDate ? Int64(date.timeIntervalSince1970 * 1000) : nil
        let lat: Double? = updateGPS ? Double(latText) : nil
        let lon: Double? = updateGPS ? Double(lonText) : nil
        do {
            let n = try await client.batchUpdateMetadata(ids: photoIds, takenAtMs: tsMs, gpsLat: lat, gpsLon: lon)
            session.showToast("已更新 \(n) 项元数据")
            onDone()
            dismiss()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }
}
