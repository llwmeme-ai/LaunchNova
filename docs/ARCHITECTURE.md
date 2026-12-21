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

## 二、文件夹拖入、拖出与布局提交

- 分页网格将“应用放入已有文件夹”与“新建或合并文件夹”分开。前者按文件夹图标矩形立即高亮，后者保留 350 毫秒的中心悬停。穿过已占用的格子时等待 180 毫秒再预览重排，松手时按实际落点立即判定。
- 滚动和窗口网格通过 SwiftUI 偏好值上报当前文件夹图标矩形。面板在统一的根视图坐标系内接收后续事件，避免滚动或卸载单元格后遗失松手。文件夹之间转移时以拖动前的布局为准，避免预览过程改变其他页面。


- 文件夹单元格在移动 6 点后发起拖动，由常驻的 `LauncherPanel` 接续后续移动和松手事件。`FolderDrag` 记录抓取偏移、原始格位和可见应用，浮层从提起到越界沿用同一个图标及偏移。
- 文件夹内按 `FolderPanelMetrics` 和实际滚动偏移命中固定格位，避免相邻图标的让位动画干扰命中。被提起的单元格保留布局空间，落点不绘制底色和边框。停留在长列表边缘时滚动并更新目标。每次预览都从原始布局计算，跳过隐藏项。越界后放弃内部预览，沿用主网格拖动流程。
- `LauncherViewModel.dragPreviewLayout` 只用于预览。原布局在拖动期间保持不变，松手且布局版本仍匹配时才提交一次。若发生取消、窗口隐藏或布局被其他操作更新，丢弃预览，清除定时器与拖动状态。
- 文件夹草稿和展开动画均校验当前文件夹 ID。仅在提交标题、关闭文件夹或开始拖出时保存有效改名，视图卸载不回写名称。
- 布局变更、撤销和重做共用提交逻辑。如果当前文件夹已被移除或不再有可见应用，立即关闭面板并恢复网格输入。单纯移动图标时复用现有搜索索引。
- 运行 `swift test --filter FolderInteractionTests` 可使用隔离的临时布局验证交互逻辑。实机回归还要检查跨出面板后松手、再次打开其他文件夹、单步撤销与重做、重启后位置及名称。

## 三、本机数据目录结构

所有用户数据保存在 `~/Library/Application Support/LaunchNova/`（不上传云端）：

```text
~/Library/Application Support/LaunchNova/
├── layout.json         # 自定义布局、文件夹与个性化覆盖（原子写入）
├── usage.json          # 使用频次与最近使用时间
├── Snapshots/          # 导入、整理、重置前自动留存的历史快照（最多 30 份）
├── CustomIcons/        # 用户为应用更换的自定义图标 PNG
└── IconCache/          # 按路径与修改时间哈希的图标磁盘缓存
```

## 四、构建与资源约定

- 不使用 SwiftPM 的 `Bundle.module`，所有 `.lproj` 本地化文件与 `AppIcon.icns` 均由 `scripts/build-app.sh` 复制至 `.app/Contents/Resources/`，代码统一通过 `Bundle.main` 读取。
- 应用“关于”页与 DMG 文件名均读取 `Resources/Info.plist` 中的 `CFBundleShortVersionString`。发布时同步递增 `CFBundleVersion`，分别使用 `--arch arm64 --dmg` 和 `--arch x86_64 --dmg` 构建两个架构的安装包。
- 签名优先使用 `SIGN_IDENTITY` 指定的身份，其次使用本机 Apple Development 证书，无可用证书时使用临时签名。

## 五、搜索、布局与文字对比度

- 搜索交互使用可滚动的惰性网格，键盘索引与鼠标悬停分离。展示结果随搜索词、隐藏选项及应用库版本更新。离屏渲染仅绘制当前视口。
- 行列变更通过 LauncherViewModel.updateGrid 统一处理。缩容使用 LayoutEngine.normalize 传递溢出项，扩容只合并原来排满的相邻页。撤销和重做提交前校验当前容量。
- 在分页模式下，编辑角标通过 PreferenceKey 将实际矩形传给指针层。角标响应点击，图标本体继续响应拖动。设置缩略图与展开文件夹读取排序后的可见展示数据，写入仍使用原始布局与稳定 ID。
- 壁纸按来源、修改时间和模糊半径缓存。每份渲染结果使用 24 × 24 灰度样本估计最低亮度，结合压暗强度判断标签颜色。颜色只作用于主网格和搜索结果，文件夹保留带阴影的白字。展开面板使用系统磨砂材质、半透明中性灰与细亮边框，开启“降低透明度”时使用不透明灰底。
- `FolderPanelMetrics` 按实际可见应用数、图标尺寸、标签开关和字号计算整行视口。展开面板与拖出判定共用居中矩形。单行标题在面板上方，横条内仅保留一行网格。长文件夹为滚动提示单独留出底边，提示消失时保持尺寸不变。
- 分页网格通过输入层、搜索与滚动网格通过 `ItemMenuOverlay` 调用 `ContextMenuBuilder`。菜单使用当前显示顺序列出带色块的可见文件夹，操作时按文件夹 ID 核验目标。跨文件夹移动只提交最终布局，撤销一次可恢复原位置和已移空的源文件夹。
- 启动台内的重命名和整理预览由 `LauncherDialogView` 显示，屏蔽下层按钮、搜索和布局快捷键，取消时丢弃草稿。启动台关闭时，从菜单栏进入整理仍使用独立窗口。
- 文件夹和外观设置共用 `VerticalScrollHint`，只在下方是否仍有内容发生变化时更新状态。两处提示均放在滚动区域下方，不覆盖图标或选项。
- 搜索栏与鼠标事件穿透区域共用尺寸。排序与更多菜单使用按钮样式保留 38 点的点击高度。进入文件夹时隐藏背景网格的辅助功能元素，返回时恢复空搜索框焦点。
- 布局快照保留原有 ISO 时间并新增可选的高精度时间和唯一文件名。旧快照仍可加载。离屏渲染只在内存中对账布局，不写回布局或导入 Spotlight 统计。
