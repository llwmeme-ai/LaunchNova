# LaunchNova 架构与数据说明

## 一、模块分层

LaunchNova 分为独立的 Swift 核心库与 macOS 应用，只有应用目标依赖 Sparkle。

1. **`LaunchNovaCore`（纯逻辑库，全量可单元测试）**
   - `Models/`：`AppRecord`、`AppCustomization`、`Folder`、`LayoutItem`、`Layout` 与全部设置枚举（`DisplayMode`、`SortMode`、`FolderPlacement`、`FolderHoverStyle`、`BackgroundStyle`、`TargetScreen`、`HotCorner`、`IdleReturnDelay`、`PrefKey`）。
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

## 二、编辑应用、拖动与布局提交

- 滚动网格、窗口、文件夹内、搜索结果和常用栏共用 `EditableAppTile`。长按与现有手势同步识别，复用分页的 500 毫秒计时与 8 点容差。原拖动手势优先，文件夹内仍按 6 点起拖，滚动网格仍按 8 点起拖。
- 面板在分发事件时跟踪左键，滚轮、拖动和按键会取消待定长按，避免松手后误启动。角标独立接收点击。松手后按 Esc 先退出编辑，再按原逻辑关闭文件夹或清空搜索。

- 全屏分页主网格中，普通按下应用后等待 500 毫秒进入编辑模式。长按与点击共用 8 点容差，按指针到按下位置的直线距离判断。超过容差即取消本次长按，移回原位也不会重新计时。文件夹图标、⌘ 多选和空白处框选保留 4 点门槛。滚动和窗口网格由 SwiftUI 判断起拖，首次达到 8 点时即可交给控制器接管。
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
└── IconCache/          # 按应用路径、图标资源版本和尺寸生成的图标磁盘缓存
```

### 图标缓存与安装完成后的恢复

- 启动时先监听目录再扫描。`AppIconSource` 在扫描线程读取应用包、`Info.plist`、可执行文件、声明的图标和 `Assets.car` 的文件标识、大小及高精度修改时间。应用路径仍是布局标识，资源变化只更新图标请求。
- `IconProvider` 和 `AppIconView` 共用带版本的请求标识。v1.0.7 首次运行时绕过旧版仅按应用目录秒级时间保存的缓存，后台预热 256 像素图标，按需重建 64 像素缩略图。用户选定的图片始终优先，恢复过程不清空 `CustomIcons` 或重置布局。
- 尚未写完的应用包不提前解析系统图标。对已就绪的包，如果系统仍返回通用占位图或全透明图，尝试读取包内声明的 `.icns`。通用图以当前系统渲染出的像素为准，包含进程首次取图时在临时目录创建并随即移除的空包样本。
- 临时图标不进入内存或磁盘缓存。可见单元格依次等待 1、3、8、20 秒重读该应用，成功即停止。若应用使用非标准图标路径，重试时仍可显示系统提供的有效图标。视图消失或请求标识变化时取消旧任务。后续目录变化仍可触发重新扫描，重试本身不会提交布局或打断拖动。
- PNG 使用独立串行队列写入，批量重建时不阻塞其他图标的读取。资源版本不同的请求使用不同的缓存键，旧任务即便稍后完成也不会覆盖新图标。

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

## 六、文件夹动画与滚动

- 分页、滚动、窗口和外观设置中的文件夹预览共用 `FolderIconView`。收起的文件夹使用独立无描边磨砂底板，九宫格单独合成。极简缩放整体，分层悬浮只缩放九宫格并增强投影，柔光只提亮底板。悬停过渡默认 200 毫秒，跟随动画速度设置。拖入高亮和按压优先于普通悬停，名称与命中区域不参与缩放。
- `PreferencesStore` 通过 `ln.folderHoverStyle` 保存选择，未设置或值无效时采用 `layered`。备份中的 `folderHoverStyle` 为可选字段，导入旧备份时不会覆盖本机选择。设置预览只使用当前展示页的可见内容，不创建实际文件夹。
- 分页模式在按下文件夹图标时预排首屏。松手前不接收面板事件，也不暴露辅助功能元素。取消、拖动或进入编辑模式时撤销预备状态。其他入口在视图挂载后启动动画。
- `FolderAnimationHost` 在独立宿主视图外层合成缩放、位移和透明度，按屏幕刷新率请求动画帧率。面板从图标中心以 18% 比例展开，按原有弹簧参数和用户速度设置收起。动画结束后释放临时绘制缓存。
- 主网格按图标合并绘制，分页容器统一跟随输入位移，最多保留相邻三页。文件夹滚动位置由滚动容器维护，拖动开始和边缘自动滚动时读取最新偏移。

## 七、应用内更新与发布

应用在正常启动时创建一个 `ApplicationUpdater`，菜单栏和「设置 → 关于」共用同一个 Sparkle 会话。未打包的程序、测试进程和离屏快照不启动更新。Sparkle 管理检查时间、检查开关、自动安装及安装前的退出流程，应用退出时仍按原流程保存布局和统计。

Apple 芯片进程使用 `SUFeedURL`，Intel 进程通过委托使用 `LaunchNovaIntelFeedURL`。两个地址分别指向 GitHub 最新正式发布下的 `appcast-arm64.xml` 和 `appcast-x86_64.xml`。清单内的 DMG 地址固定到版本标签。系统版本要求与应用一致，更新比较使用递增的构建号。

### 发布步骤

1. 同步递增 `Resources/Info.plist` 中的版本号、构建号，并在 README 的相应版本标题下用列表记录更新内容。运行 `swift test`。
2. 用同一份干净源码分别运行 `./scripts/build-app.sh --arch arm64 --dmg` 和 `./scripts/build-app.sh --arch x86_64 --dmg`。分发包使用相同的签名身份。脚本从内到外签名更新服务、框架和应用，打包时保留框架符号链接及许可文件。
3. 运行 `./scripts/make-appcasts.py`。脚本校验镜像、应用签名、架构和版本，再通过 Sparkle 工具签名安装包和更新清单。签名后修改安装包或 XML 必须重新运行脚本。
4. 在与版本匹配的 GitHub Release 草稿中上传两个 DMG 及两个 XML。核对四个文件后再发布为最新正式版。通过两个最新清单地址回读签名，检查各架构下载地址。只发布 DMG 会导致已有版本无法检查更新。

升级链依赖 `SUPublicEDKey` 对应的 EdDSA 私钥。发布机在登录钥匙串中使用账号 `com.llw.LaunchNova`。私钥不进仓库、安装包、日志或 Release。迁移发布机前按 [Sparkle 签名文档](https://sparkle-project.org/documentation/) 安全备份和迁移同一密钥。应用要求清单签名、应用标识匹配及解包前验签，禁用签名失败过期回退。请勿为已有发布链重新生成密钥。独立分发的派生版本应改用自己的标识、更新源和密钥。
