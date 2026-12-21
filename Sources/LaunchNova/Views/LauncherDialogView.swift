import SwiftUI
import LaunchNovaCore

/// 启动台内的弹窗与网格共用一个窗口，普通、编辑及窗口模式下的焦点行为一致。
struct LauncherDialogView: View {
    let dialog: LauncherViewModel.Dialog
    let viewModel: LauncherViewModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .contentShape(Rectangle())
                .onTapGesture { viewModel.dialog = nil }
            Group {
                switch dialog {
                case .rename(let item, let name):
                    RenameDialog(item: item, initialName: name, viewModel: viewModel)
                case .reorganize:
                    ReorganizeSheetView(viewModel: viewModel, showsTitle: true) { viewModel.dialog = nil }
                }
            }
            .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.2)))
            .shadow(color: .black.opacity(0.26), radius: 22, y: 8)
        }
    }
}

private struct RenameDialog: View {
    let item: LayoutItem
    let viewModel: LauncherViewModel
    @State private var name: String
    @FocusState private var focused: Bool

    init(item: LayoutItem, initialName: String, viewModel: LauncherViewModel) {
        self.item = item
        self.viewModel = viewModel
        _name = State(initialValue: initialName)
    }

    var body: some View {
        let title = L(item.folderValue == nil ? "dialog.rename_app" : "dialog.rename_folder")
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            TextField(title, text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { viewModel.confirmRename(name) }
            if item.appIDValue != nil {
                Text(L("dialog.rename_app_hint"))
                    .font(DesignSystem.Typography.sectionCaption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(L("common.cancel")) { viewModel.dialog = nil }
                    .keyboardShortcut(.cancelAction)
                Button(L("common.confirm")) { viewModel.confirmRename(name) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(item.folderValue != nil && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 360)
        .onAppear { focused = true }
    }
}
