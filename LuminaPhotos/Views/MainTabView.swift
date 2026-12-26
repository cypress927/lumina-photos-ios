import LuminaCore
import SwiftUI

struct MainTabView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        @Bindable var bindableSession = session

        TabView(selection: $bindableSession.selectedTab) {
            NavigationStack {
                PhotosHomeView()
            }
            .tabItem {
                Label("照片", systemImage: "photo.fill.on.rectangle.fill")
            }
            .tag(AppTab.photos)

            NavigationStack {
                SearchView()
            }
            .tabItem {
                Label("搜索", systemImage: "magnifyingglass")
            }
            .tag(AppTab.search)

            NavigationStack {
                ExploreView()
            }
            .tabItem {
                Label("探索", systemImage: "square.grid.2x2.fill")
            }
            .tag(AppTab.explore)

            NavigationStack {
                UploadCenterView()
            }
            .tabItem {
                Label("上传", systemImage: "icloud.and.arrow.up.fill")
            }
            .badge(session.uploadManager.activeOrPendingCount)
            .tag(AppTab.upload)

            NavigationStack {
                SystemView()
            }
            .tabItem {
                Label("系统", systemImage: "cpu.fill")
            }
            .tag(AppTab.system)
        }
        .tint(Color.accentColor)
    }
}
