import AppKit

// 应用入口：若传入 --render-snapshot 则离屏渲染 PNG 后直接退出；否则正常启动常驻菜单栏应用
MainActor.assumeIsolated {
    if let snapshotOptions = SnapshotRenderer.parseArguments() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        do {
            try SnapshotRenderer.render(options: snapshotOptions)
            exit(0)
        } catch {
            fputs("离屏快照渲染失败：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
