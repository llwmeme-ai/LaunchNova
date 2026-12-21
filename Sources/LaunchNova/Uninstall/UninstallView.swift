import AppKit
import SwiftUI
import LaunchNovaCore

/// 应用卸载窗口控制器
@MainActor
final class UninstallWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let viewModel: LauncherViewModel

    init(viewModel: LauncherViewModel) {
        self.viewModel = viewModel
    }

    func show(for app: AppRecord) {
        guard !app.isSystemApp else {
            viewModel.showToast("系统受保护应用无法卸载")
            return
        }

        window?.close()
        let root = UninstallView(app: app, viewModel: viewModel) { [weak self] in
            self?.window?.close()
        }
        let hosting = NSHostingController(rootView: root)
        let win = NSWindow(contentViewController: hosting)
        win.title = "卸载 \(viewModel.library.layout.displayName(for: app))"
        win.styleMask = [.titled, .closable]
        win.setContentSize(NSSize(width: 540, height: 480))
        win.center()
        win.delegate = self
        win.isReleasedWhenClosed = false
        window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

struct UninstallView: View {
    let app: AppRecord
    let viewModel: LauncherViewModel
    let onClose: () -> Void

    @State private var report: LeftoverScanReport?
    @State private var selectedIDs: Set<String> = []
    @State private var isScanning = true
    @State private var isRunningNow = false
    @State private var statusText: String?

    private var selectedItems: [LeftoverItem] {
        (report?.items ?? []).filter { selectedIDs.contains($0.id) }
    }

    private var selectedTotalBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 顶部应用头信息
            HStack(spacing: 14) {
                let icon = viewModel.library.iconProvider.loadIconSync(
                    for: app,
                    customIconFile: viewModel.library.layout.customizations[app.id]?.customIconFile,
                    pixelSize: 128
                )
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.library.layout.displayName(for: app))
                        .font(.headline)
                    Text(app.path)
                        .font(DesignSystem.Typography.sectionCaption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let ver = app.version {
                        Text("版本 \(ver)")
                            .font(DesignSystem.Typography.sectionCaption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }

            if isRunningNow {
                HStack {
                    Label("该应用正在运行，请先退出后再卸载。", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("退出应用") {
                        AppActions.terminate(app)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            isRunningNow = viewModel.library.isRunning(app)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
            }

            if let report, report.containersAccessDenied {
                HStack {
                    Label("未授予完全磁盘访问权限，可能无法扫描 ~/Library/Containers 中的沙盒残留。", systemImage: "lock.shield")
                        .font(DesignSystem.Typography.sectionCaption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("交互式去授权") {
                        viewModel.onRequestOpenPermissions?(.fullDiskAccess)
                    }
                        .controlSize(.small)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
            }

            if isScanning {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在扫描关联文件与残留…")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let report {
                List {
                    let grouped = Dictionary(grouping: report.items, by: \.category)
                    ForEach(LeftoverCategory.allCases, id: \.self) { category in
                        if let list = grouped[category], !list.isEmpty {
                            Section(category.rawValue) {
                                ForEach(list) { item in
                                    HStack {
                                        Toggle(isOn: Binding(
                                            get: { selectedIDs.contains(item.id) },
                                            set: { checked in
                                                if checked { selectedIDs.insert(item.id) } else { selectedIDs.remove(item.id) }
                                            }
                                        )) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(URL(fileURLWithPath: item.path).lastPathComponent)
                                                    .lineLimit(1)
                                                Text(item.path)
                                                    .font(DesignSystem.Typography.sectionCaption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }
                                        }
                                        Spacer()
                                        if item.requiresAdmin {
                                            Image(systemName: "lock.fill")
                                                .font(DesignSystem.Typography.sectionCaption)
                                                .foregroundStyle(.secondary)
                                                .help("需要管理员密码")
                                        }
                                        Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                                            .font(DesignSystem.Typography.sectionCaption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }

            if let statusText {
                Text(statusText)
                    .font(DesignSystem.Typography.sectionCaption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                Text("已选 \(selectedItems.count) 项 · 预计释放 \(ByteCountFormatter.string(fromByteCount: selectedTotalBytes, countStyle: .file))")
                    .font(DesignSystem.Typography.sectionCaption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("common.cancel")) { onClose() }
                    .keyboardShortcut(.cancelAction)
                Button("移到废纸篓", role: .destructive) {
                    performUninstall()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(selectedItems.isEmpty || isRunningNow || isScanning)
            }
        }
        .padding(20)
        .frame(width: 540, height: 480)
        .onAppear {
            isRunningNow = viewModel.library.isRunning(app)
            startScan()
        }
    }

    private func startScan() {
        isScanning = true
        let targetApp = app
        DispatchQueue.global(qos: .userInitiated).async {
            let scanned = LeftoverScanner.scan(app: targetApp)
            DispatchQueue.main.async {
                self.report = scanned
                self.selectedIDs = Set(scanned.items.filter(\.selectedByDefault).map(\.id))
                self.isScanning = false
            }
        }
    }

    private func performUninstall() {
        let result = UninstallerService.uninstall(items: selectedItems)
        if result.failedPaths.isEmpty {
            viewModel.showToast("已将 \(result.trashedCount) 个项目移到废纸篓")
            Task { await viewModel.library.rescanApps() }
            onClose()
        } else {
            statusText = "已移入废纸篓 \(result.trashedCount) 项，\(result.failedPaths.count) 项移动失败（可能被取消或受系统保护）。"
            Task { await viewModel.library.rescanApps() }
        }
    }
}
