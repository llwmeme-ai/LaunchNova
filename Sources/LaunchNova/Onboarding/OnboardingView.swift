import AppKit
import SwiftUI
import LaunchNovaCore

/// 首次启动引导向导窗口控制器
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let viewModel: LauncherViewModel
    private let triggers: TriggerCoordinator
    private let onComplete: @MainActor () -> Void

    init(
        viewModel: LauncherViewModel,
        triggers: TriggerCoordinator,
        onComplete: @escaping @MainActor () -> Void
    ) {
        self.viewModel = viewModel
        self.triggers = triggers
        self.onComplete = onComplete
    }

    func show() {
        let root = OnboardingView(
            viewModel: viewModel,
            triggers: triggers
        ) { [weak self] in
            self?.viewModel.preferences.hasCompletedOnboarding = true
            self?.window?.close()
            self?.onComplete()
        }
        let hosting = NSHostingController(rootView: root)
        let win = NSWindow(contentViewController: hosting)
        win.title = "欢迎使用 LaunchNova"
        win.styleMask = [.titled, .closable]
        win.setContentSize(NSSize(width: 560, height: 420))
        win.center()
        win.delegate = self
        win.isReleasedWhenClosed = false
        window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.preferences.hasCompletedOnboarding = true
        window = nil
    }
}

struct OnboardingView: View {
    @Bindable var viewModel: LauncherViewModel
    let triggers: TriggerCoordinator
    let onFinish: () -> Void

    @State private var step: Int = 0
    @State private var importStatus: String?

    var body: some View {
        VStack(spacing: 20) {
            Group {
                switch step {
                case 0: welcomeStep
                case 1: modeStep
                case 2: migrateStep
                default: shortcutStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { idx in
                        Circle()
                            .fill(idx == step ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: 7, height: 7)
                    }
                }
                Spacer()
                if step > 0 {
                    Button("上一步") { step -= 1 }
                }
                if step < 3 {
                    Button("继续") { step += 1 }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("开始使用 LaunchNova") { onFinish() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24)
        .frame(width: 560, height: 420)
    }

    private var welcomeStep: some View {
        VStack(spacing: 14) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon).resizable().frame(width: 80, height: 80)
            }
            Text("欢迎使用 LaunchNova")
                .font(.title.bold())
            Text("找回熟悉的高级启动台体验：Liquid Glass 质感、中文拼音首字母搜索、多级撤销、智能分类，完全免费且无任何后台遥测。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
        }
    }

    private var modeStep: some View {
        VStack(spacing: 16) {
            Text("选择偏好的显示模式")
                .font(.title2.bold())
            HStack(spacing: 12) {
                modeOption(.fullScreenPaged, title: "全屏分页", desc: "经典全屏 Launchpad 体验", icon: "rectangle.grid.3x2")
                modeOption(.fullScreenScroll, title: "全屏滚动", desc: "全屏上下流式浏览", icon: "scroll")
                modeOption(.window, title: "现代窗口", desc: "悬浮玻璃圆角面板", icon: "macwindow")
            }
        }
    }

    private func modeOption(_ mode: DisplayMode, title: String, desc: String, icon: String) -> some View {
        let selected = viewModel.preferences.displayMode == mode
        return Button {
            viewModel.preferences.displayMode = mode
        } label: {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 24))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                Text(title).font(.headline)
                Text(desc).font(DesignSystem.Typography.sectionCaption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 130)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: selected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var migrateStep: some View {
        VStack(spacing: 14) {
            Text("迁移你的现有布局")
                .font(.title2.bold())
            Text("以只读副本方式导入，不会修改系统原有数据；也可以稍后在“设置 → 数据与备份”中导入 .lnova 备份文件。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)

            VStack(spacing: 10) {
                if SystemLaunchpadImporter.isAvailable() {
                    Button("一键导入系统旧启动台布局") {
                        if let summary = try? SystemLaunchpadImporter.importLayout(
                            installedApps: viewModel.library.allApps,
                            capacity: viewModel.preferences.pageCapacity
                        ) {
                            viewModel.applyLayoutChange(summary.layout)
                            importStatus = "已导入系统启动台布局（\(summary.importedAppCount) 个应用、\(summary.importedFolderCount) 个文件夹）"
                        }
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Text("未检测到系统旧启动台数据，将直接为您生成清爽的默认布局。")
                        .font(DesignSystem.Typography.sectionCaption)
                        .foregroundStyle(.secondary)
                }
            }

            if let importStatus {
                Label(importStatus, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(DesignSystem.Typography.sectionCaption)
            }
        }
    }

    private var shortcutStep: some View {
        VStack(spacing: 16) {
            Text("随时一键唤起")
                .font(.title2.bold())
            Text("默认快捷键为 ⌥Space，你可以随时在设置中更改或配置触发角与 F4 键。")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HotKeyRecorderView(
                keyCode: Binding(
                    get: { viewModel.preferences.hotKeyCode },
                    set: { viewModel.preferences.hotKeyCode = $0 }
                ),
                modifiers: Binding(
                    get: { viewModel.preferences.hotKeyModifiers },
                    set: { viewModel.preferences.hotKeyModifiers = $0 }
                ),
                onChanged: { triggers.applyAll() }
            )
        }
    }
}
