import LuminaCore
import PhotosUI
import SwiftUI

struct SearchView: View {
    @Environment(AppSession.self) private var session

    @State private var queryText = ""
    @State private var suggestions: [SuggestionItem] = []
    @State private var hits: [SearchHit] = []
    @State private var parsedChips: [ParsedChip] = []
    @State private var totalMatches: Int = 0
    @State private var tookMs: UInt64 = 0
    @State private var semanticUsed: Bool = false
    @State private var customBannerTitle: String?

    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?

    // Filters
    @State private var showFiltersSheet = false
    @State private var filterMediaType: String = ""
    @State private var filterOrientation: String = ""
    @State private var filterFavoriteOnly: Bool = false
    @State private var filterUseDateRange: Bool = false
    @State private var filterDateFrom: Date = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
    @State private var filterDateTo: Date = Date()
    @State private var filterCamera: String = ""
    @State private var filterLocation: String = ""

    // Visual search
    @State private var imageSearchItem: PhotosPickerItem?
    @State private var lightboxSelection: LightboxSelection?
    @State private var showSaveSmartAlbumAlert = false
    @State private var smartAlbumName = ""

    private let quickSyntaxExamples: [(String, String)] = [
        ("收藏照片", "is:fav"),
        ("图内文字 OCR", "ocr:"),
        ("全部视频", "type:video"),
        ("RAW 原片", "type:raw"),
        ("竖构图", "orient:portrait"),
        ("横构图", "orient:landscape"),
        ("最近 30 天", "最近30天")
    ]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                searchBarHeader

                if !hasSearched && queryText.trimmingCharacters(in: .whitespaces).isEmpty {
                    quickSyntaxSection
                    if !suggestions.isEmpty {
                        suggestionsList
                    }
                } else if !suggestions.isEmpty && !hasSearched {
                    suggestionsList
                }

                if hasSearched {
                    resultsHeader
                    if !parsedChips.isEmpty {
                        chipsStrip
                    }
                    if isSearching {
                        ProgressView("正在混合检索（语义 + 全文 + 结构化）...")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 50)
                    } else if let errorMessage {
                        ContentUnavailableView("搜索失败", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                            .padding(.top, 40)
                    } else if hits.isEmpty {
                        ContentUnavailableView(
                            "未找到匹配的媒体",
                            systemImage: "magnifyingglass",
                            description: Text("尝试更宽泛的关键词、自然语言描述，或调整筛选条件")
                        )
                        .padding(.top, 50)
                    } else {
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(Array(hits.enumerated()), id: \.element.id) { idx, hit in
                                let badge: String? = {
                                    if let ms = hit.matchedTimestampMs {
                                        return "▶ \(LuminaFormatters.formatDuration(ms: ms))"
                                    }
                                    return nil
                                }()
                                PhotoGridCell(
                                    item: hit.timelineItem,
                                    thumbURL: session.client?.thumbURL(photoId: hit.id),
                                    badgeText: badge
                                )
                                .onTapGesture {
                                    lightboxSelection = LightboxSelection(
                                        items: hits.map(\.timelineItem),
                                        startIndex: idx,
                                        initialTimestampMs: hit.matchedTimestampMs
                                    )
                                }
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                PhotosPicker(selection: $imageSearchItem, matching: .images, photoLibrary: .shared()) {
                    Image(systemName: "camera.viewfinder")
                }

                Button {
                    showFiltersSheet = true
                } label: {
                    Image(systemName: hasActiveFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
        }
        .task {
            await loadSuggestions(for: "")
            await handlePendingExternalRequest()
        }
        .onChange(of: session.pendingSearchQuery) { _, _ in
            Task { await handlePendingExternalRequest() }
        }
        .onChange(of: session.pendingSimilarPhotoId) { _, _ in
            Task { await handlePendingExternalRequest() }
        }
        .onChange(of: queryText) { _, newValue in
            hasSearched = false
            Task {
                try? await Task.sleep(for: .milliseconds(220))
                if queryText == newValue {
                    await loadSuggestions(for: newValue)
                }
            }
        }
        .onChange(of: imageSearchItem) { _, newItem in
            guard let newItem else { return }
            imageSearchItem = nil
            Task { await runVisualSearch(item: newItem) }
        }
        .fullScreenCover(item: $lightboxSelection) { sel in
            LightboxView(
                items: sel.items,
                startIndex: sel.startIndex,
                initialTimestampMs: sel.initialTimestampMs,
                onMutated: {
                    session.notifyLibraryMutated()
                    Task { await executeSearch() }
                }
            )
        }
        .sheet(isPresented: $showFiltersSheet) {
            advancedFilterSheet
        }
        .alert("保存为智能相册", isPresented: $showSaveSmartAlbumAlert) {
            TextField("智能相册名称", text: $smartAlbumName)
            Button("取消", role: .cancel) {}
            Button("保存") {
                Task { await saveAsSmartAlbum() }
            }
        } message: {
            Text("当前查询「\(queryText)」将保存为动态更新的智能相册。")
        }
    }

    private var hasActiveFilters: Bool {
        !filterMediaType.isEmpty || !filterOrientation.isEmpty || filterFavoriteOnly || filterUseDateRange || !filterCamera.isEmpty || !filterLocation.isEmpty
    }

    private var searchBarHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("搜自然语言 / ocr:发票 / 东京 / 收藏", text: $queryText)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit {
                    Task { await executeSearch() }
                }

            if !queryText.isEmpty || hasSearched {
                Button {
                    clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 14)
    }

    private var quickSyntaxSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("快捷语法 & 自然语言示例")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickSyntaxExamples, id: \.1) { title, token in
                        Button {
                            if token.hasSuffix(":") {
                                queryText = token
                            } else {
                                queryText = token
                                Task { await executeSearch() }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(title)
                                Text(token)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color(.secondarySystemBackground), in: Capsule())
                        }
                        .foregroundStyle(.primary)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private var suggestionsList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(queryText.isEmpty ? "推荐检索（人物 / 地点 / 标签 / 历史）" : "搜索建议")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)

            VStack(spacing: 0) {
                ForEach(Array(suggestions.prefix(15).enumerated()), id: \.element.id) { idx, item in
                    Button {
                        queryText = item.query
                        Task { await executeSearch() }
                    } label: {
                        HStack(spacing: 10) {
                            if let faceId = item.avatarFaceId {
                                LuminaAsyncImage(
                                    url: session.client?.faceThumbURL(faceId: faceId),
                                    thumbHash: nil,
                                    contentMode: .fill
                                )
                                .frame(width: 28, height: 28)
                                .clipShape(Circle())
                            } else {
                                Image(systemName: suggestionIcon(kind: item.kind))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 28)
                            }

                            Text(item.label)
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Spacer()

                            if let cnt = item.count {
                                Text("\(cnt)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }

                    if idx < min(15, suggestions.count) - 1 {
                        Divider().padding(.leading, 52)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 14)
        }
    }

    private var resultsHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                if let customBannerTitle {
                    Text(customBannerTitle)
                        .font(.subheadline.weight(.semibold))
                }
                HStack(spacing: 6) {
                    Text("共 \(totalMatches) 项")
                        .font(.caption.weight(.semibold))
                    Text("· \(tookMs) ms")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if semanticUsed {
                        Text("AI 语义")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                }
            }

            Spacer()

            if !queryText.trimmingCharacters(in: .whitespaces).isEmpty {
                Button {
                    smartAlbumName = queryText
                    showSaveSmartAlbumAlert = true
                } label: {
                    Label("存为智能相册", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
    }

    private var chipsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(parsedChips) { chip in
                    Text(chip.label)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private var advancedFilterSheet: some View {
        NavigationStack {
            Form {
                Section("媒体类型与构图") {
                    Picker("媒体类型", selection: $filterMediaType) {
                        Text("不限").tag("")
                        Text("照片").tag("photo")
                        Text("视频").tag("video")
                        Text("RAW").tag("raw")
                    }
                    Picker("画面方向", selection: $filterOrientation) {
                        Text("不限").tag("")
                        Text("横图").tag("landscape")
                        Text("竖图").tag("portrait")
                        Text("方图").tag("square")
                    }
                    Toggle("仅看收藏", isOn: $filterFavoriteOnly)
                }

                Section("日期范围") {
                    Toggle("启用日期筛选", isOn: $filterUseDateRange)
                    if filterUseDateRange {
                        DatePicker("开始日期", selection: $filterDateFrom, displayedComponents: .date)
                        DatePicker("结束日期", selection: $filterDateTo, displayedComponents: .date)
                    }
                }

                Section("设备与地点") {
                    TextField("相机型号（如 Sony / iPhone）", text: $filterCamera)
                    TextField("地点关键词（如 东京 / 北京）", text: $filterLocation)
                }

                Section {
                    Button("重置全部筛选", role: .destructive) {
                        filterMediaType = ""
                        filterOrientation = ""
                        filterFavoriteOnly = false
                        filterUseDateRange = false
                        filterCamera = ""
                        filterLocation = ""
                    }
                }
            }
            .navigationTitle("高级筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showFiltersSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("搜索") {
                        showFiltersSheet = false
                        Task { await executeSearch() }
                    }
                }
            }
        }
    }

    // MARK: - Logic

    private func suggestionIcon(kind: String) -> String {
        switch kind {
        case "person": return "person.crop.circle"
        case "location": return "mappin.and.ellipse"
        case "tag": return "tag"
        case "camera": return "camera"
        case "history": return "clock"
        default: return "magnifyingglass"
        }
    }

    private func clearSearch() {
        queryText = ""
        hits = []
        parsedChips = []
        customBannerTitle = nil
        hasSearched = false
        errorMessage = nil
    }

    private func loadSuggestions(for q: String) async {
        guard let client = session.client else { return }
        if let list = try? await client.suggest(query: q) {
            suggestions = list
        }
    }

    private func handlePendingExternalRequest() async {
        if let q = session.pendingSearchQuery {
            session.pendingSearchQuery = nil
            queryText = q
            await executeSearch()
        } else if let photoId = session.pendingSimilarPhotoId {
            session.pendingSimilarPhotoId = nil
            await runFindSimilar(photoId: photoId)
        }
    }

    private func executeSearch() async {
        guard let client = session.client else { return }
        isSearching = true
        hasSearched = true
        customBannerTitle = nil
        errorMessage = nil

        var req = SearchRequest(q: queryText.trimmingCharacters(in: .whitespacesAndNewlines), limit: 200)
        if !filterMediaType.isEmpty { req.mediaType = filterMediaType }
        if !filterOrientation.isEmpty { req.orientation = filterOrientation }
        if filterFavoriteOnly { req.favoriteOnly = true }
        if filterUseDateRange {
            req.dateFrom = Int64(filterDateFrom.timeIntervalSince1970 * 1000)
            req.dateTo = Int64(filterDateTo.timeIntervalSince1970 * 1000)
        }
        if !filterCamera.isEmpty { req.camera = filterCamera }
        if !filterLocation.isEmpty { req.location = filterLocation }

        do {
            let resp = try await client.search(req)
            hits = resp.items
            parsedChips = resp.chips
            totalMatches = resp.total
            tookMs = resp.tookMs
            semanticUsed = resp.semanticUsed
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }

    private func runFindSimilar(photoId: Int64) async {
        guard let client = session.client else { return }
        isSearching = true
        hasSearched = true
        customBannerTitle = "与照片 #\(photoId) 相似的结果"
        parsedChips = []
        errorMessage = nil

        do {
            let resp = try await client.findSimilar(photoId: photoId, limit: 60)
            hits = resp.items
            totalMatches = resp.items.count
            tookMs = resp.tookMs
            semanticUsed = resp.sourceEngine == "clip"
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }

    private func runVisualSearch(item: PhotosPickerItem) async {
        guard let client = session.client else { return }
        isSearching = true
        hasSearched = true
        customBannerTitle = "以图搜图结果"
        parsedChips = []
        errorMessage = nil

        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw LuminaAPIError.networkError("无法读取所选图片")
            }
            let resp = try await client.searchByImage(imageData: data)
            hits = resp.items
            totalMatches = resp.items.count
            tookMs = resp.tookMs
            semanticUsed = resp.sourceEngine == "clip"
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }

    private func saveAsSmartAlbum() async {
        guard let client = session.client else { return }
        let name = smartAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            _ = try await client.createAlbum(name: name, isSmart: true, smartQuery: queryText)
            session.showToast("已创建智能相册「\(name)」")
            session.notifyLibraryMutated()
        } catch {
            session.showToast(error.localizedDescription)
        }
    }
}
