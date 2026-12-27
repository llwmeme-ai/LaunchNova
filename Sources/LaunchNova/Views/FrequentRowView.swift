import SwiftUI
import LaunchNovaCore

/// 可选的常用应用横条：以克制单层玻璃胶囊形式呈现在搜索栏下方
struct FrequentRowView: View {
    let apps: [AppRecord]
    let interaction: InteractionController
    private var viewModel: LauncherViewModel { interaction.viewModel }
    let isSnapshotMode: Bool

    var body: some View {
        if !apps.isEmpty {
            HStack(spacing: DesignSystem.Spacing.sm) {
                Text(L("launcher.frequent"))
                    .font(DesignSystem.Typography.sectionCaption)
                    .foregroundStyle(DesignSystem.Palette.labelSecondary)
                    .fixedSize()

                ForEach(apps, id: \.id) { app in
                    Button {
                        interaction.activateTile(app)
                    } label: {
                        FrequentMiniTile(
                            app: app,
                            displayName: viewModel.library.layout.displayName(for: app),
                            customIconFile: viewModel.library.layout.customizations[app.id]?.customIconFile,
                            isSnapshotMode: isSnapshotMode,
                            iconProvider: viewModel.library.iconProvider
                        )
                    }
                    .buttonStyle(.plain)
                    .modifier(EditableAppTile(app: app, interaction: interaction, compact: true))
                    .help(viewModel.library.layout.displayName(for: app))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .novaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), darkness: 0.46, isSnapshotMode: isSnapshotMode)
        }
    }
}

private struct FrequentMiniTile: View {
    let app: AppRecord
    let displayName: String
    let customIconFile: String?
    let isSnapshotMode: Bool
    let iconProvider: IconProvider

    @State private var image: NSImage?
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            if let img = resolvedImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else {
                Color.clear.frame(width: 28, height: 28)
            }
            Text(displayName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignSystem.Palette.labelPrimary)
                .lineLimit(1)
                .frame(maxWidth: 84, alignment: .leading)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hovered ? Color.white.opacity(0.12) : Color.clear)
        )
        .scaleEffect(hovered ? 1.03 : 1.0)
        .animation(isSnapshotMode ? nil : DesignSystem.Motion.quick, value: hovered)
        .onHover { hovered = $0 }
        .task(id: "\(app.id)|freq|\(customIconFile ?? "")") {
            guard !isSnapshotMode else { return }
            image = nil
            let loaded = await iconProvider.loadIcon(for: app, customIconFile: customIconFile, pixelSize: 64)
            if !Task.isCancelled { image = loaded }
        }
    }

    private var resolvedImage: NSImage? {
        if let image { return image }
        if isSnapshotMode {
            return iconProvider.loadIconSync(for: app, customIconFile: customIconFile, pixelSize: 64)
        }
        return iconProvider.cachedIcon(for: app, customIconFile: customIconFile, pixelSize: 64)
    }
}
