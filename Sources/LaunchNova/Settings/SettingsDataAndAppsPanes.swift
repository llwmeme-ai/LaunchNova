import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LaunchNovaCore

// MARK: - 5. 应用管理分页（扫描目录 / 隐藏应用 / 自定义项）
struct SettingsAppsPane: View {
    @Bindable var viewModel: LauncherViewModel

    private var hiddenApps: [AppRecord] {
        viewModel.library.allApps.filter { viewModel.library.layout.isAppHidden($0.id) }
    }

    private var customizedApps: [AppRecord] {
        viewModel.library.allApps.filter { app in
            guard let c = viewModel.library.layout.customizations[app.id] else { return false }
            return (c.customName != nil && !c.customName!.isEmpty) || c.customIconFile != nil
        }
    }

    var body: some View {
        Form {
            Section("额外应用扫描目录") {
                if viewModel.preferences.customScanPaths.isEmpty {
                    Text("默认已自动扫描 /Applications、/System/Applications、~/Applications 等标准目录，无需任何额外磁盘权限。")
                        .font(DesignSystem.Typography.sectionCaption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.preferences.customScanPaths, id: \.self) { path in
                        HStack {
                            Text(path).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("移除") {
                                viewModel.preferences.customScanPaths.removeAll { $0 == path }
                                viewModel.library.restartDirectoryWatcher()
                                Task { await viewModel.library.rescanApps() }
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                        }
                    }
                }
                HStack {
                    Button("添加扫描目录…") { addScanDirectory() }
                    Spacer()
                    Button("立即重新扫描") {
                        Task { await viewModel.library.rescanApps() }
                    }
                }
            }

            Section("隐藏的应用（\(hiddenApps.count)）") {
                if hiddenApps.isEmpty {
                    Text("暂无隐藏的应用").foregroundStyle(.secondary)
                } else {
                    ForEach(hiddenApps, id: \.id) { app in
                        HStack {
                            Text(viewModel.library.layout.displayName(for: app))
                            Spacer()
                            Button("取消隐藏") {
                                let updated = LayoutEngine.setHidden(
                                    viewModel.library.layout,
                                    appIDs: [app.id],
                                    hidden: false,
                                    capacity: viewModel.preferences.pageCapacity
                                )
                                viewModel.applyLayoutChange(updated)
                            }
                        }
                    }
                }
            }

            Section("自定义名称与图标（\(customizedApps.count)）") {
                if customizedApps.isEmpty {
                    Text("在启动台中右键任意应用即可重命名或更换专属图标").foregroundStyle(.secondary)
                } else {
                    ForEach(customizedApps, id: \.id) { app in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(viewModel.library.layout.displayName(for: app))
                                Text("原名：\(app.name)").font(DesignSystem.Typography.sectionCaption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("恢复默认") {
                                var updated = LayoutEngine.setCustomName(viewModel.library.layout, appID: app.id, customName: nil)
                                updated = LayoutEngine.setCustomIcon(updated, appID: app.id, iconFile: nil)
                                viewModel.applyLayoutChange(updated)
                                viewModel.library.iconProvider.invalidate(appPath: app.path)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func addScanDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if !viewModel.preferences.customScanPaths.contains(url.path) {
                viewModel.preferences.customScanPaths.append(url.path)
                viewModel.library.restartDirectoryWatcher()
                Task { await viewModel.library.rescanApps() }
            }
        }
    }
}

// MARK: - 6. 数据与备份分页（系统启动台导入 / .lnova 备份 / 布局历史快照 / 重置）
struct SettingsDataPane: View {
    @Bindable var viewModel: LauncherViewModel
    @State private var snapshots: [LayoutSnapshotInfo] = []
    @State private var statusMessage: String?
    @State private var failureMessage: String?

    private let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()

    var body: some View {
        Form {
            if let msg = failureMessage {
                Section {
                    Label(msg, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            } else if let msg = statusMessage {
                Section {
                    Label(msg, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }

            Section("迁移系统启动台布局（只读副本方式，不改动系统数据）") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("导入系统旧启动台布局")
                        Text(SystemLaunchpadImporter.isAvailable() ? "已检测到系统 Launchpad 数据库" : "未检测到系统启动台数据")
                            .font(DesignSystem.Typography.sectionCaption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("导入") { importFromSystemLaunchpad() }
                        .disabled(!SystemLaunchpadImporter.isAvailable())
                }
            }

            Section("备份与跨设备迁移（.lnova）") {
                HStack {
                    Button("导出布局备份…") { exportBackup() }
                    Button("导入布局备份…") { importBackup() }
                    Spacer()
                    Button("重置为默认布局", role: .destructive) { resetToDefault() }
                }
            }

            Section("布局历史快照（最多保留 30 份）") {
                if snapshots.isEmpty {
                    Text("在导入、整理或重置前会自动创建快照，方便随时一键还原。")
                        .font(DesignSystem.Typography.sectionCaption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(snapshots) { snap in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snap.reason)
                                Text(dateFormatter.string(from: snap.createdAt))
                                    .font(DesignSystem.Typography.sectionCaption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("恢复") { restoreSnapshot(snap) }
                            Button("删除", role: .destructive) { deleteSnapshot(snap) }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { reloadSnapshots() }
    }

    private func reloadSnapshots() {
        snapshots = viewModel.library.snapshotStore.listSnapshots()
    }

    private func importFromSystemLaunchpad() {
        do {
            let summary = try SystemLaunchpadImporter.importLayout(
                installedApps: viewModel.library.allApps,
                capacity: viewModel.preferences.pageCapacity
            )
            try viewModel.library.createAutoSnapshot(reason: "导入系统启动台前")
            viewModel.preferences.sortMode = .custom
            viewModel.applyLayoutChange(summary.layout)
            viewModel.goToPage(0)
            reloadSnapshots()
            failureMessage = nil
            statusMessage = "已成功导入系统启动台：\(summary.importedAppCount) 个应用、\(summary.importedFolderCount) 个文件夹"
        } catch {
            failureMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    private func exportBackup() {
        let panel = NSSavePanel()
        panel.title = "导出 LaunchNova 布局备份"
        panel.nameFieldStringValue = "LaunchNova-Backup.lnova"
        panel.allowedContentTypes = [UTType(filenameExtension: "lnova") ?? .json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let backup = LaunchNovaBackup(
                    layout: viewModel.library.layout,
                    preferences: viewModel.preferences.toBackupPreferences()
                )
                let data = try BackupCodec.encode(backup)
                try data.write(to: url, options: .atomic)
                failureMessage = nil
                statusMessage = "已导出备份至：\(url.lastPathComponent)"
            } catch {
                failureMessage = "导出失败：\(error.localizedDescription)"
            }
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.title = "选择 .lnova 备份文件"
        panel.allowedContentTypes = [UTType(filenameExtension: "lnova") ?? .json, .json]
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                let backup = try BackupCodec.decode(data)
                try viewModel.library.createAutoSnapshot(reason: "导入备份文件前")
                if let prefs = backup.preferences {
                    viewModel.preferences.applyBackupPreferences(prefs)
                }
                let reconciled = LayoutEngine.reconcile(
                    backup.layout,
                    installed: viewModel.library.allApps,
                    capacity: viewModel.preferences.pageCapacity,
                    markNewAsBadge: false
                )
                viewModel.applyLayoutChange(reconciled)
                reloadSnapshots()
                failureMessage = nil
                statusMessage = "已恢复备份：\(url.lastPathComponent)"
            } catch {
                failureMessage = "导入备份失败：\(error.localizedDescription)"
            }
        }
    }

    private func restoreSnapshot(_ snap: LayoutSnapshotInfo) {
        do {
            let restored = try viewModel.library.snapshotStore.loadSnapshot(at: snap.fileURL)
            try viewModel.library.createAutoSnapshot(reason: "恢复快照前")
            let reconciled = LayoutEngine.reconcile(
                restored,
                installed: viewModel.library.allApps,
                capacity: viewModel.preferences.pageCapacity,
                markNewAsBadge: false
            )
            viewModel.applyLayoutChange(reconciled)
            reloadSnapshots()
            failureMessage = nil
            statusMessage = "已恢复快照：\(snap.reason)"
        } catch {
            failureMessage = "恢复失败：\(error.localizedDescription)"
        }
    }

    private func deleteSnapshot(_ snap: LayoutSnapshotInfo) {
        do {
            try viewModel.library.snapshotStore.deleteSnapshot(at: snap.fileURL)
            failureMessage = nil
            statusMessage = nil
            reloadSnapshots()
        } catch {
            failureMessage = "删除快照失败：\(error.localizedDescription)"
        }
    }

    private func resetToDefault() {
        do {
            try viewModel.library.createAutoSnapshot(reason: "重置默认布局前")
        } catch {
            failureMessage = "无法创建快照，未重置布局。\(error.localizedDescription)"
            return
        }
        let fresh = LayoutEngine.reconcile(
            Layout(),
            installed: viewModel.library.allApps,
            capacity: viewModel.preferences.pageCapacity,
            markNewAsBadge: false
        )
        viewModel.preferences.sortMode = .custom
        viewModel.applyLayoutChange(fresh)
        viewModel.goToPage(0)
        reloadSnapshots()
        failureMessage = nil
        statusMessage = "已重置为默认布局（可通过历史快照还原）"
    }
}

// MARK: - 7. 可交互式权限分页
struct SettingsPermissionsPane: View {
    let triggers: TriggerCoordinator

    var body: some View {
        InteractivePermissionsView(
            initialExpanded: nil,
            isStandaloneSheet: false
        ) { kind in
            if kind == .accessibility {
                triggers.applyAll()
            }
        }
    }
}

// MARK: - 8. 关于分页
struct SettingsAboutPane: View {
    @ObservedObject private var updates = ApplicationUpdater.shared

    private var versionString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "开发版"
    }

    var body: some View {
        VStack(spacing: 16) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 84, height: 84)
            }
            Text("LaunchNova")
                .font(.title.bold())
            Text("版本 \(versionString)（macOS 26+ 原生版）")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(L("updates.about"))
                .multilineTextAlignment(.center)
                .font(.body)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 40)
            Form {
                Section {
                    HStack {
                        if let lastCheck = updates.lastCheck {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("updates.last_check"))
                                Text(lastCheck, format: .dateTime.year().month().day().hour().minute())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text(L("updates.title"))
                        }
                        Spacer()
                        Button(L("updates.check")) { updates.check() }
                            .disabled(!updates.canCheck)
                    }
                    Toggle(L("updates.automatic"), isOn: Binding(
                        get: { updates.checksAutomatically }, set: updates.setAutomaticChecks
                    ))
                    Toggle(L("updates.install"), isOn: Binding(
                        get: { updates.checksAutomatically && updates.installsAutomatically },
                        set: updates.setAutomaticInstallation
                    ))
                    .disabled(!updates.checksAutomatically)
                }
            }
            .formStyle(.grouped)
            .frame(maxWidth: 480)
        }
        .padding(.top, 36)
    }
}
