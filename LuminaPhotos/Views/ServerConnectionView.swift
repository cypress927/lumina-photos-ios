import LuminaCore
import SwiftUI

struct ServerConnectionView: View {
    @Environment(AppSession.self) private var session

    @State private var urlInput: String = ""
    @State private var isConnecting: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    brandHeader
                    connectionCard
                    if !session.recentServers.isEmpty {
                        recentServersSection
                    }
                    tipsCard
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if urlInput.isEmpty {
                    urlInput = session.serverURLString.isEmpty ? "http://192.168.1.100:8088" : session.serverURLString
                }
            }
        }
    }

    private var brandHeader: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.31, green: 0.55, blue: 1.0), Color(red: 0.55, green: 0.36, blue: 0.96)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 76, height: 76)
                    .shadow(color: Color.accentColor.opacity(0.35), radius: 14, y: 6)

                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text("Lumina Photos")
                .font(.title.bold())
            Text("极速个人本地云相册 · iOS 客户端")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 18)
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("服务器地址")
                .font(.headline)

            HStack(spacing: 10) {
                Image(systemName: "server.rack")
                    .foregroundStyle(.secondary)
                TextField("http://192.168.1.100:8088", text: $urlInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit { performConnect() }

                if !urlInput.isEmpty {
                    Button {
                        urlInput = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color(.separator).opacity(0.4), lineWidth: 1)
            )

            if let errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }

            Button {
                performConnect()
            } label: {
                HStack {
                    if isConnecting {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: "bolt.horizontal.fill")
                    }
                    Text(isConnecting ? "正在连接..." : "连接到 Lumina")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isConnecting || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(18)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var recentServersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("最近连接")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(session.recentServers.enumerated()), id: \.element) { idx, server in
                    HStack {
                        Button {
                            urlInput = server
                            performConnect()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .foregroundStyle(.secondary)
                                Text(server)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 12)
                            .padding(.horizontal, 14)
                        }

                        Button(role: .destructive) {
                            session.removeRecentServer(server)
                        } label: {
                            Image(systemName: "trash")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.trailing, 12)
                        }
                    }
                    if idx < session.recentServers.count - 1 {
                        Divider().padding(.leading, 40)
                    }
                }
            }
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("局域网连接提示", systemImage: "wifi")
                .font(.subheadline.weight(.semibold))
            Text("1. 请确保手机与运行 Lumina 的主机处于同一局域网（或已配置反向代理 / 内网穿透）。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("2. 启动服务端时使用 `--host 0.0.0.0`，或在 Web 端「AI 算力与模型」中开启「允许局域网访问」。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func performConnect() {
        let target = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        isConnecting = true
        errorMessage = nil
        Task {
            do {
                _ = try await session.connect(to: target)
            } catch {
                errorMessage = error.localizedDescription
            }
            isConnecting = false
        }
    }
}
