import AppKit
import SwiftUI

/// 独立可交互权限引导弹窗（当开启手势/F4 或卸载缺权限时自动呼出，高亮聚焦对应权限卡片）
@MainActor
final class PermissionsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let onPermissionGranted: @MainActor (PermissionKind) -> Void

    init(onPermissionGranted: @escaping @MainActor (PermissionKind) -> Void) {
        self.onPermissionGranted = onPermissionGranted
    }

    func show(focusing kind: PermissionKind? = nil) {
        let root = VStack(spacing: 0) {
            InteractivePermissionsView(
                initialExpanded: kind,
                isStandaloneSheet: true,
                onPermissionGranted: onPermissionGranted
            )
            Divider()
            HStack {
                Text("授权变更会自动实时生效，无需重启 LaunchNova")
                    .font(DesignSystem.Typography.sectionCaption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("common.done")) { [weak self] in
                    self?.window?.close()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 560, height: 500)

        if let existing = window {
            existing.contentViewController = NSHostingController(rootView: root)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(contentViewController: NSHostingController(rootView: root))
        win.title = "授予系统权限"
        win.styleMask = [.titled, .closable]
        win.setContentSize(NSSize(width: 560, height: 500))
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

/// 可交互式权限管理与引导视图（同时复用于「设置 → 权限」与独立权限向导弹窗）
struct InteractivePermissionsView: View {
    let initialExpanded: PermissionKind?
    let isStandaloneSheet: Bool
    let onPermissionGranted: @MainActor (PermissionKind) -> Void

    @State private var statuses: [PermissionKind: PermissionStatus] = [:]
    @State private var expandedKind: PermissionKind?
    @State private var justGrantedKind: PermissionKind?
    @State private var pulseActive: Bool = false
    @State private var pollTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 顶部说明横幅
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("获取应用列表与统计使用频次不需要任何权限")
                            .font(.subheadline.weight(.semibold))
                        Text("以下三项均为可选增强权限，支持拖拽应用图标至系统设置列表一键添加，勾选后 1 秒内自动生效。")
                            .font(DesignSystem.Typography.sectionCaption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: DesignSystem.Radius.card, style: .continuous)
                        .fill(Color.green.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignSystem.Radius.card, style: .continuous)
                        .strokeBorder(Color.green.opacity(0.22), lineWidth: 1)
                )

                // 刚刚授完权的即时反馈条
                if let granted = justGrantedKind {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(.green)
                        Text("“\(granted.title)”已成功授权并自动生效！")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.green)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.green.opacity(0.12))
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // 3 张可交互权限卡片
                ForEach(PermissionKind.allCases) { kind in
                    permissionCard(for: kind)
                }
            }
            .padding(20)
        }
        .onAppear {
            refreshAll(triggerCallback: false)
            if let initial = initialExpanded {
                expandedKind = initial
            } else {
                // 默认自动展开第一项尚未授权的权限，方便直接交互
                expandedKind = PermissionKind.allCases.first { !(statuses[$0]?.isGranted ?? false) }
            }
            startPolling()
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                pulseActive = true
            }
        }
        .onDisappear {
            pollTask?.cancel()
            pollTask = nil
        }
    }

    private func permissionCard(for kind: PermissionKind) -> some View {
        let status = statuses[kind] ?? .notDetermined
        let isExpanded = (expandedKind == kind)
        let accent = Color(hex: kind.tintColorHex) ?? .accentColor

        return VStack(alignment: .leading, spacing: 0) {
            // 卡片头部（点击可展开/收起交互向导）
            HStack(spacing: 12) {
                Image(systemName: kind.systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(status.isGranted ? Color.green : accent)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(kind.title)
                            .font(.headline)
                        statusPill(status)
                    }
                    Text(kind.summary)
                        .font(DesignSystem.Typography.sectionCaption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if status.isGranted {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.green)
                } else {
                    Button(isExpanded ? "收起指引" : "去授权") {
                        withAnimation(DesignSystem.Motion.quick) {
                            expandedKind = isExpanded ? nil : kind
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(14)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(DesignSystem.Motion.quick) {
                    expandedKind = isExpanded ? nil : kind
                }
            }

            // 展开后的可交互授权引导区
            if isExpanded {
                Divider()
                    .padding(.horizontal, 14)

                VStack(alignment: .leading, spacing: 12) {
                    if kind.supportsDragDropToSettings {
                        // 步骤 1：打开系统设置
                        HStack(alignment: .center, spacing: 10) {
                            stepBadge("1")
                            Text("打开系统设置对应页面（如弹窗请点击“打开系统设置”）")
                                .font(.subheadline)
                            Spacer()
                            Button("打开系统设置") {
                                PermissionCenter.request(kind)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }

                        // 步骤 2：可交互拖拽芯片 + 访达定位
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .center, spacing: 10) {
                                stepBadge("2")
                                Text("在列表中开启 LaunchNova；若未找到，直接将下方图标拖入系统设置列表即可添加")
                                    .font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            HStack(spacing: 12) {
                                draggableAppChip
                                Spacer()
                                Button {
                                    PermissionCenter.revealCurrentAppInFinder()
                                } label: {
                                    Label("在访达中定位", systemImage: "folder")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(.leading, 30)
                        }

                        // 步骤 3：自动检测脉动指示
                        if !status.isGranted {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 7, height: 7)
                                    .opacity(pulseActive ? 1.0 : 0.25)
                                Text("正在自动监测授权状态，您在系统设置中开启后将自动生效…")
                                    .font(DesignSystem.Typography.sectionCaption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.leading, 30)
                            .padding(.top, 2)
                        }
                    } else {
                        // 访达自动化：支持一键直接触发原生授权确认弹窗
                        HStack(alignment: .center, spacing: 10) {
                            stepBadge("1")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(status == .denied ? "您此前拒绝了访达自动化，请在系统设置中重新勾选 LaunchNova" : "点击下方按钮将直接弹出系统确认框，点击“允许”即可立即完成授权")
                                    .font(.subheadline)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Button(status == .denied ? "打开系统设置" : "立即请求授权") {
                                PermissionCenter.request(.automation) { updated in
                                    handleStatusUpdate(kind: .automation, newStatus: updated)
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.card, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.card, style: .continuous)
                .strokeBorder(
                    status.isGranted ? Color.green.opacity(0.32) : (isExpanded ? accent.opacity(0.45) : Color.secondary.opacity(0.18)),
                    lineWidth: isExpanded ? 1.4 : 1
                )
        )
    }

    /// 可真实拖放到系统设置列表中的 LaunchNova.app 交互芯片
    private var draggableAppChip: some View {
        let appURL = PermissionCenter.currentAppBundleURL()
        return HStack(spacing: 10) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("LaunchNova.app")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("按住拖入系统设置列表")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "hand.draw")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                .foregroundStyle(Color.accentColor.opacity(0.65))
        )
        .onDrag {
            NSItemProvider(object: appURL as NSURL)
        }
        .help("按住并将 LaunchNova.app 拖拽到系统设置的权限列表中即可快速添加")
    }

    private func stepBadge(_ num: String) -> some View {
        Text(num)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(Circle().fill(Color.accentColor.opacity(0.85)))
    }

    private func statusPill(_ status: PermissionStatus) -> some View {
        Text(status.badgeText)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(status.isGranted ? .green : (status == .denied ? .red : .orange))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill((status.isGranted ? Color.green : (status == .denied ? Color.red : Color.orange)).opacity(0.14))
            )
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { break }
                refreshAll(triggerCallback: true)
            }
        }
    }

    private func refreshAll(triggerCallback: Bool) {
        for kind in PermissionKind.allCases {
            let latest = PermissionCenter.status(for: kind)
            if triggerCallback {
                handleStatusUpdate(kind: kind, newStatus: latest)
            } else {
                statuses[kind] = latest
            }
        }
    }

    private func handleStatusUpdate(kind: PermissionKind, newStatus: PermissionStatus) {
        let oldStatus = statuses[kind]
        statuses[kind] = newStatus
        if oldStatus != .granted && newStatus == .granted {
            onPermissionGranted(kind)
            withAnimation(DesignSystem.Motion.standard) {
                justGrantedKind = kind
                // 刚刚授完权的自动折叠，若还有其他待授权限则保持安静清爽
                if expandedKind == kind {
                    expandedKind = nil
                }
            }
        }
    }
}
