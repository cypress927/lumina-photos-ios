import Foundation
import LuminaCore
import Observation
import SwiftUI

enum ColorSchemePreference: String, CaseIterable, Identifiable {
    case system
    case dark
    case light

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .dark: return "深色"
        case .light: return "浅色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

enum AppTab: Hashable {
    case photos
    case search
    case explore
    case upload
    case system
}

@MainActor
@Observable
final class AppSession {
    private static let serverURLKey = "lumina.server.url"
    private static let recentServersKey = "lumina.server.recents"
    private static let themeKey = "lumina.theme.preference"

    var serverURLString: String
    var recentServers: [String]
    var colorSchemePreference: ColorSchemePreference {
        didSet {
            UserDefaults.standard.set(colorSchemePreference.rawValue, forKey: Self.themeKey)
        }
    }

    var client: LuminaAPIClient?
    var systemStatus: SystemStatusResponse?
    var livePipeline: PipelineStatus?
    var liveBackupProgress: BackupProgress?

    var isConnected: Bool { client != nil }
    var selectedTab: AppTab = .photos
    var pendingSearchQuery: String?
    var pendingSimilarPhotoId: Int64?
    var libraryRevision: Int = 0

    var toastMessage: String?
    private var toastTask: Task<Void, Never>?
    private var sseTask: Task<Void, Never>?

    let uploadManager = UploadManager()

    init() {
        let saved = UserDefaults.standard.string(forKey: Self.serverURLKey) ?? ""
        self.serverURLString = saved
        self.recentServers = UserDefaults.standard.stringArray(forKey: Self.recentServersKey) ?? []
        let savedTheme = UserDefaults.standard.string(forKey: Self.themeKey) ?? ColorSchemePreference.system.rawValue
        self.colorSchemePreference = ColorSchemePreference(rawValue: savedTheme) ?? .system

        if let url = LuminaFormatters.normalizeServerURL(saved) {
            let apiClient = LuminaAPIClient(baseURL: url)
            self.client = apiClient
            self.uploadManager.configure(client: apiClient) { [weak self] added in
                guard let self else { return }
                if added > 0 {
                    self.libraryRevision += 1
                    Task { await self.refreshSystemStatus() }
                }
            }
            self.startSSE()
            Task { await self.refreshSystemStatus() }
        }
    }

    func connect(to rawURL: String) async throws -> SystemStatusResponse {
        guard let url = LuminaFormatters.normalizeServerURL(rawURL) else {
            throw LuminaAPIError.invalidURL(rawURL)
        }
        let testClient = LuminaAPIClient(baseURL: url)
        let status = try await testClient.getSystemStatus()

        let normalized = url.absoluteString
        self.serverURLString = normalized
        UserDefaults.standard.set(normalized, forKey: Self.serverURLKey)

        var recents = self.recentServers.filter { $0 != normalized }
        recents.insert(normalized, at: 0)
        if recents.count > 8 { recents = Array(recents.prefix(8)) }
        self.recentServers = recents
        UserDefaults.standard.set(recents, forKey: Self.recentServersKey)

        self.client = testClient
        self.systemStatus = status
        self.livePipeline = status.pipeline
        self.libraryRevision += 1

        self.uploadManager.configure(client: testClient) { [weak self] added in
            guard let self else { return }
            if added > 0 {
                self.libraryRevision += 1
                Task { await self.refreshSystemStatus() }
            }
        }

        self.startSSE()
        self.showToast("已连接到 Lumina (\(status.stats.totalPhotos) 张媒体)")
        return status
    }

    func disconnect() {
        sseTask?.cancel()
        sseTask = nil
        client = nil
        systemStatus = nil
        livePipeline = nil
        liveBackupProgress = nil
    }

    func removeRecentServer(_ url: String) {
        recentServers.removeAll { $0 == url }
        UserDefaults.standard.set(recentServers, forKey: Self.recentServersKey)
    }

    func refreshSystemStatus() async {
        guard let client else { return }
        do {
            let status = try await client.getSystemStatus()
            self.systemStatus = status
            self.livePipeline = status.pipeline
        } catch {
            // Keep existing status silently on transient errors
        }
    }

    func notifyLibraryMutated() {
        libraryRevision += 1
        Task { await refreshSystemStatus() }
    }

    func jumpToSearch(query: String) {
        pendingSearchQuery = query
        selectedTab = .search
    }

    func jumpToSimilar(photoId: Int64) {
        pendingSimilarPhotoId = photoId
        selectedTab = .search
    }

    func showToast(_ message: String, duration: TimeInterval = 2.4) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task {
            try? await Task.sleep(for: .seconds(duration))
            if !Task.isCancelled {
                toastMessage = nil
            }
        }
    }

    private func startSSE() {
        sseTask?.cancel()
        guard let client else { return }
        sseTask = Task { [weak self] in
            var backoffSec: UInt64 = 1
            while !Task.isCancelled {
                do {
                    let stream = client.streamEvents()
                    backoffSec = 1
                    for try await event in stream {
                        if Task.isCancelled { break }
                        await MainActor.run {
                            self?.handle(event: event)
                        }
                    }
                } catch {
                    if Task.isCancelled { break }
                }
                try? await Task.sleep(for: .seconds(backoffSec))
                backoffSec = min(15, backoffSec * 2)
            }
        }
    }

    private func handle(event: LuminaServerEvent) {
        switch event {
        case .pipeline(let status):
            livePipeline = status
        case .photoAdded:
            libraryRevision += 1
            Task { await refreshSystemStatus() }
        case .backup(let progress):
            let wasRunning = liveBackupProgress?.running ?? false
            liveBackupProgress = progress
            if wasRunning && !progress.running {
                if let msg = progress.message, !msg.isEmpty {
                    showToast(msg)
                }
                Task { await refreshSystemStatus() }
            }
        }
    }
}
