import AppKit
import SwiftUI

struct AboutView: View {
    let openHelp: () -> Void
    @State private var update: UpdateStatus = .idle
    @State private var checkTask: Task<Void, Never>?
    @State private var package: ReleaseInfo.Download?

    var body: some View {
        HStack(spacing: 13) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 66, height: 66)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Startile").font(.system(size: 29, weight: .bold))
                Text("macOS 磁贴启动器")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)

        Section("帮助与更新") {
            LabeledContent {
                Link("反馈与建议…", destination: ReleaseInfo.feedback)
            } label: {
                Label("意见反馈", systemImage: "bubble.left")
            }
            LabeledContent {
                actionButton("打开帮助", action: openHelp)
            } label: {
                Label("使用指南", systemImage: "questionmark.circle")
            }
            LabeledContent {
                HStack(spacing: 9) {
                    if update.busy {
                        ProgressView().controlSize(.small).accessibilityLabel(update.text ?? "正在检查更新")
                    }
                    if let package, !update.busy {
                        actionButton("安装更新") { install(package) }
                    } else {
                        actionButton("检查更新", action: check).disabled(update.busy)
                    }
                }
            } label: {
                Label("软件更新", systemImage: "arrow.down.circle")
            }
            if let text = update.text {
                HStack(spacing: 8) {
                    Text(text).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if update.showsReleases {
                        Link("查看发布页", destination: ReleaseInfo.releases)
                    }
                }
            }
        }
        .onDisappear {
            if update != .installing {
                checkTask?.cancel()
                package?.discard()
                package = nil
                update = .idle
            }
        }

        Section("支持 Startile") {
            HStack(spacing: 16) {
                if let url = Bundle.main.url(forResource: "PaymentQR", withExtension: "png"),
                   let qr = NSImage(contentsOf: url) {
                    Image(nsImage: qr)
                        .resizable()
                        .interpolation(.none)
                        .scaledToFit()
                        .frame(width: 130, height: 130)
                        .padding(8)
                        .background(.white, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel("微信收款二维码")
                }
                VStack(alignment: .leading, spacing: 9) {
                    Text("请作者喝杯咖啡").font(.headline)
                    Text("Startile 免费开源。").foregroundStyle(.secondary)
                    Link(destination: ReleaseInfo.repository) {
                        Label("在 GitHub 点星", systemImage: "star")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
        }
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(minWidth: 66)
        }
    }

    private func check() {
        update = .checking
        checkTask = Task { @MainActor in
            do {
                let release = try await ReleaseInfo.checkForUpdate()
                guard !Task.isCancelled else { return }
                guard let release else { update = .current; return }
                update = .downloading(release.version.text)
                let download = try await ReleaseInfo.download(release)
                guard !Task.isCancelled else { download.discard(); return }
                package = download
                update = .ready(release.version.text)
            } catch {
                guard !Task.isCancelled else { return }
                update = .failed((error as? ReleaseInfo.CheckError)?.localizedDescription
                                 ?? "无法连接 GitHub，请检查网络后重试。")
            }
        }
    }

    private func install(_ download: ReleaseInfo.Download) {
        update = .installing
        checkTask = Task { @MainActor in
            defer { download.discard(); package = nil }
            do {
                try await ReleaseInfo.install(download, at: Bundle.main.bundleURL)
                download.discard()
                NSApp.terminate(nil)
            } catch {
                update = .failed(error.localizedDescription)
            }
        }
    }

    private enum UpdateStatus: Equatable {
        case idle, checking, current, downloading(String), ready(String), installing, failed(String)

        var busy: Bool {
            switch self {
            case .checking, .downloading, .installing: true
            default: false
            }
        }

        var text: String? {
            switch self {
            case .idle, .checking: nil
            case .current: "已是最新版（\(ReleaseInfo.version)）。"
            case .downloading(let version): "正在下载 \(version)…"
            case .ready(let version): "\(version) 已下载，安装后会重新打开 Startile。"
            case .installing: "正在安装更新…"
            case .failed(let message): message
            }
        }

        var showsReleases: Bool {
            switch self {
            case .failed: true
            default: false
            }
        }
    }
}
