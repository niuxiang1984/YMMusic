#if os(iOS)
import SwiftUI

/// Settings entry for the lightweight WebDAV backup, shown for every
/// platform below the storage section.
struct WebDAVBackupSection: View {
    @ObservedObject private var backup = WebDAVBackupService.shared

    var body: some View {
        Section("备份与恢复") {
            NavigationLink {
                WebDAVBackupView()
            } label: {
                HStack {
                    Label("WebDAV 备份", systemImage: "externaldrive")
                    Spacer()
                    Text(backup.statusSummary)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

private struct WebDAVBackupView: View {
    @ObservedObject private var backup = WebDAVBackupService.shared
    @State private var serverURL = ""
    @State private var username = ""
    @State private var password = ""
    @State private var restoreCandidate: WebDAVBackupService.BackupEntry?

    var body: some View {
        Form {
            Section("WebDAV 服务器") {
                TextField("服务器地址（https://…）", text: $serverURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("账号", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("密码", text: $password)
                Button("保存并测试连接") {
                    saveConfig()
                    Task { await backup.testConnection() }
                }
                .disabled(backup.isBusy)
            }
            .pageFormRows()

            Section("备份") {
                Button("立即备份") {
                    saveConfig()
                    Task { await backup.backupNow() }
                }
                .disabled(backup.isBusy)
                Text("轻量备份包含设置、本地收藏与歌单、自定义音源、自定义封面和播放队列；不含已下载和导入的歌曲文件，也不含各平台登录状态。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .pageFormRows()

            Section("恢复") {
                if backup.backups.isEmpty {
                    Text("暂无备份")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(backup.backups) { entry in
                        Button(entry.name) { restoreCandidate = entry }
                            .disabled(backup.isBusy)
                    }
                }
            }
            .pageFormRows()

            if backup.isBusy {
                Section { ProgressView("处理中…") }
                    .pageFormRows()
            } else if let message = backup.statusMessage {
                Section { Text(message).foregroundStyle(.secondary) }
                    .pageFormRows()
            }
        }
        .scrollContentBackground(.hidden)
        .background { FlowingLightBackground() }
        .navigationTitle("WebDAV 备份")
        .onAppear {
            serverURL = backup.serverURL
            username = backup.username
            password = backup.password
            Task { await backup.refreshBackups() }
        }
        .alert("恢复这个备份？", isPresented: Binding(
            get: { restoreCandidate != nil },
            set: { if !$0 { restoreCandidate = nil } }
        )) {
            Button("恢复", role: .destructive) {
                if let entry = restoreCandidate {
                    saveConfig()
                    Task { await backup.restore(entry) }
                }
                restoreCandidate = nil
            }
            Button("取消", role: .cancel) { restoreCandidate = nil }
        } message: {
            Text("恢复会覆盖当前的设置、本地收藏与歌单、自定义音源和自定义封面。")
        }
    }

    private func saveConfig() {
        backup.serverURL = serverURL
        backup.username = username
        backup.password = password
    }
}
#endif
