# LaunchNova 架构与数据说明

## 一、模块分层

LaunchNova 采用零第三方依赖的双 Target 原生 Swift 架构：

1. **`LaunchNovaCore`（纯逻辑库，全量可单元测试）**
   - `Models/`：`AppRecord`、`AppCustomization`、`Folder`、`LayoutItem`、`Layout` 与全部设置枚举（`DisplayMode`、`SortMode`、`FolderPlacement`、`BackgroundStyle`、`TargetScreen`、`HotCorner`、`IdleReturnDelay`、`PrefKey`）。
   - `Layout/`：纯函数布局引擎 `LayoutEngine`（溢出级联、多选跨页移动、建/合并/解散文件夹、隐藏索引映射、应用对账、紧凑整理）、网格度量 `GridMetrics`、6 维排序计算 `SortEngine`。
   - `Search/`：`PinyinTransformer`（基于 `CFStringTransform` 的全拼与首字母提取，支持英文驼峰拆分）与预建索引 `SearchIndex`（精确/前缀/词前缀/首字母/包含/模糊子序列多级打分 + 使用频次加权）。
   - `Scan/`：`AppScanner`（标准目录 + 1 层子目录扫描，排除后台应用与自身）、`DirectoryWatcher`（FSEvents 1 秒聚合监听）、`CategoryMapper`（Apple 分类到中文文件夹映射与智能分类预览）。
   - `Usage/`：`UsageStore`（基于本机运行通知与 Spotlight 元数据冷启动的无权限使用频次存储，5 秒节流原子落盘）。
   - `Persistence/`：`PersistenceStore`、`SnapshotStore`（自动快照，保留 30 份）、`BackupCodec`（`.lnova` JSON 编解码）。
   - `Import/`：`SQLiteReader`（先复制 `.sqlite` / `-wal` / `-shm` 三件套到临时目录再只读打开）、`SystemLaunchpadImporter`。
   - `Uninstall/`：`LeftoverScanner`（扫描应用本体及 `~/Library`、`/Library` 各类关联残留并统计磁盘占用）。

2. **`LaunchNova`（macOS 原生 App）**
   - `Design/DesignSystem.swift`：集中定义所有视觉 Token（圆角、字号、中性配色、柔和投影、弹簧动效、`NovaGlassSurface` 液态玻璃修饰器与编辑抖动修饰器）。
   - `Launcher/`：常驻 `LauncherPanel`、`LauncherWindowController`、`LauncherViewModel`（多级撤销栈与状态源）、`InputCaptureView`（AppKit 透明输入层，避开搜索与页码区域）、`InteractionController`（拖拽、框选、长按、触控板跟手翻页）、`ContextMenuBuilder`（原生右键菜单）。
   - `Views/`：显式 `.position()` 坐标分页网格、搜索栏、常用行、文件夹展开大面板、拖拽浮层、框选矩形与整理布局窗口。
   - `Triggers/`：Carbon `HotKeyCenter`、`HotCornerMonitor`（含系统触发角冲突检测）、`SystemKeyTap`（CGEventTap 拦截 F4、实验性捏合与按键探测）、`TriggerCoordinator`。
   - `Settings/`、`Onboarding/`、`Uninstall/`：系统设置风格 8 分页偏好窗口、首次启动引导与安全废纸篓卸载窗口。

## 二、本机数据目录结构

所有用户数据保存在 `~/Library/Application Support/LaunchNova/`（不上传云端）：

```text
~/Library/Application Support/LaunchNova/
├── layout.json         # 自定义布局、文件夹与个性化覆盖（原子写入）
├── usage.json          # 使用频次与最近使用时间
├── Snapshots/          # 导入、整理、重置前自动留存的历史快照（最多 30 份）
├── CustomIcons/        # 用户为应用更换的自定义图标 PNG
└── IconCache/          # 按路径与修改时间哈希的图标磁盘缓存
```

## 三、构建与资源约定

- 不使用 SwiftPM 的 `Bundle.module`，所有 `.lproj` 本地化文件与 `AppIcon.icns` 均由 `scripts/build-app.sh` 复制至 `.app/Contents/Resources/`，代码统一通过 `Bundle.main` 读取。
- 仅构建 Apple Silicon（`arm64`）原生产物，并使用固定的本地开发证书签名，确保辅助功能等 TCC 权限在升级重编后不失效。
