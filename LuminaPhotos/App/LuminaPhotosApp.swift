import LuminaCore
import SwiftUI

@main
struct LuminaPhotosApp: App {
    @State private var session = AppSession()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .preferredColorScheme(session.colorSchemePreference.colorScheme)
        }
    }
}

private struct RootView: View {
    @Environment(AppSession.self) private var session

    var body: some View {
        Group {
            if session.isConnected {
                MainTabView()
            } else {
                ServerConnectionView()
            }
        }
        .overlay(alignment: .top) {
            if let toast = session.toastMessage {
                ToastBanner(message: toast)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: session.toastMessage)
    }
}

private struct ToastBanner: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.black.opacity(0.82), in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .padding(.horizontal, 20)
    }
}
