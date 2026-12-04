import AppKit

// ============================================================
//  ThumbnailGrid — 壁纸库网格（分页）
//
//  布局：N 列 × M 行，每页固定容量，底部「上一页 / 页码 / 下一页」。
//  为什么分页而不是滚动：图库大时一维横滚要翻十几屏，网格+分页能
//  把「我在哪、总共多少」讲清楚，且不需要自定义滚轮映射。
//
//  只负责展示与选择，不做任何壁纸应用动作。
// ============================================================

// MARK: - 卡片容器视图

/// 只有 NSView 能通过 menu(for:) 参与右键菜单；
/// NSCollectionViewItem 是 NSResponder，不处理鼠标事件，
/// 所以卡片根视图用这个子类把右键转出去。
final class CardView: NSView {
    var onRightClick: (() -> NSMenu?)?
    /// 单击：立刻通知选中（不等双击判定）
    var onSingleClick: (() -> Void)?
    /// 双击：进入重命名
    var onDoubleClick: (() -> Void)?

    /// 拖拽开始：由外部提供素材路径与拖拽快照。
    /// 返回 nil 表示当前卡片不可拖（例如文件已丢失）。
    var dragPayload: (() -> (path: String, snapshot: NSImage)?)?
    /// 拖拽开始/结束时通知（用于临时隐藏选中环）
    var onDragStateChange: ((Bool) -> Void)?

    /// 触发拖拽所需的最小位移。低于这个值仍按单击处理。
    private static let dragThreshold: CGFloat = 4
    private var mouseDownPoint: NSPoint?
    /// 本次拖拽的素材路径（会话结束时要用）
    private var dragPath: String?

    override func menu(for event: NSEvent) -> NSMenu? {
        onRightClick?()
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        // 单击：在 mouseDown 就提交选中，求即时反馈。
        // 只在 clickCount == 1 时选中；第二次按下不能再次触发，
        // 否则「双击」会被拆成两次单击。
        if event.clickCount == 1 {
            onSingleClick?()
        }
        // 刻意不调 super.mouseDown：
        // NSCollectionViewItem 的默认实现会在按下时把焦点交给视图链上最近的
        // 可编辑控件（右栏的名称框 / 数值框 / 顶栏搜索框），
        // 表现为「只是点了一下界面，输入框就进入了编辑态」。
        // 选中与双击我们都自己处理了，不需要它转发。
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        // 双击：抬手时按 clickCount 判定，进入重命名。
        if event.clickCount == 2 {
            onDoubleClick?()
        }
        // 同样不转发，避免 super 再次改焦点
    }

    // MARK: - 拖拽出库（拖到屏幕上应用壁纸）

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint,
              let payload = dragPayload?() else { return }

        let now = convert(event.locationInWindow, from: nil)
        let dx = now.x - start.x, dy = now.y - start.y
        // 位移不足时不算拖拽，仍交给单击逻辑
        guard (dx * dx + dy * dy) >= (Self.dragThreshold * Self.dragThreshold) else { return }

        // 只发起一次：清掉起点，避免同一次拖动反复 beginDraggingSession
        mouseDownPoint = nil

        let pb = NSPasteboardItem()
        // 自有类型：屏幕覆盖层只认这个，窗口的导入区只认 fileURL，
        // 两者互不干扰。
        pb.setString(payload.path, forType: WallpaperDrag.type)
        // 同时给 fileURL，让素材也能拖到访达或其它 App
        pb.setString(URL(fileURLWithPath: payload.path).absoluteString,
                     forType: .fileURL)

        let item = NSDraggingItem(pasteboardWriter: pb)
        let snap = payload.snapshot
        let size = snap.size
        // 把快照中心对准光标：系统默认以左下角为锚会显得「偏」
        let frame = NSRect(x: now.x - size.width / 2,
                           y: now.y - size.height / 2,
                           width: size.width, height: size.height)
        item.setDraggingFrame(frame, contents: snap)

        dragPath = payload.path
        onDragStateChange?(true)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true

        // 只有开启「拖拽应用壁纸」才显示屏幕提示卡片。
        // 关掉时拖拽只用于把文件复制出去。
        if Settings.dragToApplyEnabled {
            DropCoordinator.shared.begin(path: payload.path)
        }
    }
}

// MARK: - 拖拽约定

enum WallpaperDrag {
    /// 图库素材的自有拖拽类型。用自有 UTI 而不是 fileURL，
    /// 是为了让「拖到屏幕上应用」和「拖文件进窗口导入」严格区分开。
    static let type = NSPasteboard.PasteboardType("app.walllocus.wallpaper")
}

extension CardView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // 拖出应用（甩到屏幕上）用 copy：源素材不动
        context == .outsideApplication ? .copy : .generic
    }

    /// 拖拽会话结束：无论成功、取消还是失败，都必须收掉提示方块，
    /// 否则会留下幽灵窗口。
    func draggingSession(_ session: NSDraggingSession,
                         endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        DropCoordinator.shared.end()
        dragPath = nil
        // 结束（含取消）都要恢复选中环
        onDragStateChange?(false)
    }
}

// MARK: - 单个卡片

/// 按图片原始比例绘制并裁圆角的图片视图。
///
/// 直接给 NSImageView 设 layer.cornerRadius 不够：图片比框小时
/// （竖图常见），圆角加在框的边缘，图片自己那块小矩形仍是直角。
/// 这里在 draw 时先算出图片按比例缩放后的实际矩形，只对它裁圆角。
final class RoundedImageView: NSImageView {
    var cornerRadius: CGFloat = 8

    /// 图片在 bounds 中实际占据的矩形（等比缩放后居中）。
    /// 角标（绿色在用点、视频角标）要贴这个矩形，而不是整个 bounds ——
    /// 否则竖图两侧留白、横图上下留白，角标位置会随图片比例漂移。
    var imageRect: NSRect {
        guard let image, image.size.width > 0, image.size.height > 0 else {
            return bounds
        }
        let scale = min(bounds.width / image.size.width,
                        bounds.height / image.size.height)
        let drawW = image.size.width * scale
        let drawH = image.size.height * scale
        return NSRect(x: bounds.midX - drawW / 2,
                      y: bounds.midY - drawH / 2,
                      width: drawW, height: drawH)
    }

    /// 填充模式：裁切填满 bounds，而不是等比缩放后留白。
    /// 照片 App 的「正方形」视图就是这个行为。
    var fillsSquare = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, image.size.width > 0, image.size.height > 0 else { return }

        NSGraphicsContext.saveGraphicsState()
        let rect = fillsSquare ? bounds : imageRect
        let path = NSBezierPath(roundedRect: rect,
                                xRadius: cornerRadius, yRadius: cornerRadius)
        path.addClip()

        if fillsSquare {
            // 填充模式 = 「填充（裁剪边缘）」：等比放大到铺满，多余部分裁掉。
            //
            // 不能直接 image.draw(in: bounds) —— 那会把图按 bounds 的宽高
            // 强行拉伸，横图压扁、竖图拉长，比例全失。
            // 正确做法是按短边算缩放比，让长边溢出，再居中裁切。
            let sx = bounds.width / image.size.width
            let sy = bounds.height / image.size.height
            let scale = max(sx, sy)          // 取大者：短边刚好铺满
            let dw = image.size.width * scale
            let dh = image.size.height * scale
            let dst = NSRect(x: bounds.midX - dw / 2,
                             y: bounds.midY - dh / 2,
                             width: dw,
                             height: dh)
            image.draw(in: dst, from: .zero, operation: .sourceOver, fraction: 1.0)
        } else {
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}
final class ThumbnailItem: NSCollectionViewItem {

    static let identifier = NSUserInterfaceItemIdentifier("ThumbnailItem")
    /// 卡片基准尺寸（不改，作为等比缩放的比例来源）。
    static let baseCardSize = NSSize(width: 112, height: 112)
    /// 当前实际尺寸，随窗口大小变化。
    static var cardSize = NSSize(width: 112, height: 112)
    /// 缩略图高度跟随卡片尺寸：卡片变高时缩略图同步变高，
    /// 否则卡片宽/高比会失真（列数看起来会跳变）。
    /// 卡片高 92 时原值为 70，即缩略图约占卡片高的 76%。
    /// 是否显示文件名（隐藏时缩略图占满卡片高度）
    static var showsFileNames = true
    /// 全局网格样式（所有卡片共享）。由顶栏的样式切换按钮改动。
    static var fillsSquare = false
    static var thumbHeight: CGFloat {
        // 两种模式都按正方形渲染（照片 App 的网格本身就是正方形）。
        // 区别只在图片怎么摆：间距模式等比装入、填充模式裁切铺满。
        if fillsSquare {
            return max(1, round(cardSize.width - 4))
        }
        // 间距模式：缩略图区是正方形，但图片在其中等比装入
        return max(1, round(cardSize.width - 4))
    }

    private let thumbView = RoundedImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let badge = NSImageView()
    /// 「正在使用」角标：左上角小圆点
    private let inUseDot = NSView()
    /// 缩略图高度约束（卡片尺寸变化时更新它，让缩略图跟着变大变小）
    private var thumbHeightConstraint: NSLayoutConstraint?
    /// 防止 viewDidLayout 里重复排队
    private var badgeNeedsLayout = false

    /// 生成拖拽用的快照图。
    ///
    /// 必须与 RoundedImageView 的绘制方式一致 —— 按比例缩放「装进」框内、
    /// 只对图片实际占据的矩形裁圆角 —— 否则拖到屏幕外的样子会和网格里
    /// 看到的不一样（竖图尤其明显）。
    ///
    /// 尺寸取 thumbView 的当前尺寸（随窗口列数变化），不含文件名。
    func makeDragSnapshot() -> NSImage? {
        guard let image = thumbView.image, image.size.width > 0, image.size.height > 0 else {
            return nil
        }
        let box = thumbView.bounds.size
        guard box.width > 1, box.height > 1 else { return nil }

        let scale = min(box.width / image.size.width, box.height / image.size.height)
        let drawW = image.size.width * scale
        let drawH = image.size.height * scale
        let rect = NSRect(x: (box.width - drawW) / 2,
                          y: (box.height - drawH) / 2,
                          width: drawW, height: drawH)
        let radius = thumbView.cornerRadius

        let snap = NSImage(size: box, flipped: false) { _ in
            NSGraphicsContext.saveGraphicsState()
            let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
            path.addClip()
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        // 透明底：卡片本身没有底色，拖拽时不该出现一块深灰
        return snap
    }

    private(set) var representedPath: String?
    /// 单击卡片（即时选中，不等双击判定窗口）
    var onSingleClick: ((String) -> Void)?
    /// 双击卡片（用于进入重命名）
    var onDoubleClick: ((String) -> Void)?
    /// 右键卡片，由外部提供菜单
    var onContextMenu: ((String, NSView) -> NSMenu?)?

    override var isSelected: Bool {
        didSet { updateSelectionRing() }
    }

    override func loadView() {
        let v = CardView()
        v.onRightClick = { [weak self] in
            guard let self, let path = self.representedPath else { return nil }
            return self.onContextMenu?(path, self.view)
        }
        v.onSingleClick = { [weak self] in
            guard let self, let path = self.representedPath else { return }
            self.onSingleClick?(path)
        }
        v.onDoubleClick = { [weak self] in
            guard let self, let path = self.representedPath else { return }
            self.onDoubleClick?(path)
        }
        // 拖拽快照：用当前缩略图按卡片「实际显示尺寸」重绘，
        // 保证拖到屏幕外时与网格里看到的大小、圆角、裁切完全一致。
        v.dragPayload = { [weak self] in
            guard let self, let path = self.representedPath else { return nil }
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            guard let snap = self.makeDragSnapshot() else { return nil }
            return (path, snap)
        }
        v.onDragStateChange = { [weak self] dragging in
            // 拖拽期间隐藏选中环：拖着的图旁边挂着粗蓝边像残影
            self?.suppressSelectionRing = dragging
        }
        v.wantsLayer = true
        // 照片 App 的图片没有卡片边框，只有一个圆角矩形的图片本身。
        // 选中态仍用描边，但平时不画边框。
        v.layer?.cornerRadius = 8
        v.layer?.borderWidth = 0
        v.layer?.borderColor = NSColor.clear.cgColor
        view = v

        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.wantsLayer = true
        thumbView.cornerRadius = 8
        thumbView.layer?.masksToBounds = true
        // 不加底色：图片按比例缩放后若有留边，就让它透出底层玻璃，
        // 否则会看到一圈深灰的「相框」。
        thumbView.layer?.backgroundColor = NSColor.clear.cgColor
        thumbView.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(thumbView)

        nameLabel.font = NSFont.systemFont(ofSize: 10)
        nameLabel.textColor = .secondaryLabelColor
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(nameLabel)

        // 视频角标
        badge.image = NSImage(systemSymbolName: "play.circle.fill",
                              accessibilityDescription: nil)
        badge.contentTintColor = NSColor(white: 1, alpha: 0.92)
        badge.isHidden = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(badge)

        // 「正在使用」圆点：绿色小圆，位于缩略图左上角
        inUseDot.wantsLayer = true
        inUseDot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        inUseDot.layer?.cornerRadius = 4
        inUseDot.layer?.borderWidth = 1.5
        inUseDot.layer?.borderColor = NSColor(white: 1, alpha: 0.85).cgColor
        inUseDot.isHidden = true
        inUseDot.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(inUseDot)

        NSLayoutConstraint.activate([
            thumbView.topAnchor.constraint(equalTo: v.topAnchor, constant: 2),
            thumbView.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
            thumbView.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -2),
            // 高度直接等于宽度 —— 这是「永远正方形」的唯一可靠写法。
            //
            // 之前用 thumbHeightConstraintSetup(v) 把高度写死成 Self.thumbHeight
            // （= 静态 cardSize.width - 4）。cardSize 是全局静态值，
            // 而 cell 的实际宽度由 FlowLayout 的 itemSize 决定，两者更新时机不同步，
            // 于是切换列数后高度与宽度不相等：竖图被拉长、横图被压扁、
            // 同一行里有的像方形有的不像。绑定 widthAnchor 从根上消除这个竞态。
            thumbView.heightAnchor.constraint(equalTo: thumbView.widthAnchor),

            nameLabel.topAnchor.constraint(equalTo: thumbView.bottomAnchor, constant: 2),
            nameLabel.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
            nameLabel.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -2),

            badge.trailingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: -4),
            badge.bottomAnchor.constraint(equalTo: thumbView.bottomAnchor, constant: -4),
            badge.widthAnchor.constraint(equalToConstant: 16),
            badge.heightAnchor.constraint(equalToConstant: 16),

            // 位置由 refreshBadgePositions() 按图片实际矩形手动设定，
            // 不能用约束贴 thumbView 的角 —— 那样竖图/横图的点位置会不一样。
            inUseDot.widthAnchor.constraint(equalToConstant: 8),
            inUseDot.heightAnchor.constraint(equalToConstant: 8),
        ])

        // 这里刻意不装 NSClickGestureRecognizer：
        // 手势识别器会先拦截鼠标事件做判定，判定窗口约等于系统双击间隔（~500ms），
        // 期间 CardView 收不到 mouseDown/mouseUp，表现就是「点一下要缓半秒才亮」。
        // 双击改由 CardView 依据 event.clickCount 自己判断。
    }

    /// 拖拽期间临时隐藏选中环：拖拽时卡片带着粗边框像残影
    var suppressSelectionRing = false {
        didSet { updateSelectionRing() }
    }

    /// 把「在用」绿点贴到图片实际绘制区域的左上角。
    /// 图片等比缩放后并不铺满卡片，所以必须跟随 imageRect。
    func refreshBadgePositions() {
        guard thumbView.bounds.width > 1 else { return }
        let r = thumbView.imageRect
        let size: CGFloat = 8
        let inset: CGFloat = 4
        inUseDot.frame = NSRect(x: r.minX + inset,
                                y: r.maxY - size - inset,
                                width: size, height: size)
    }

    private func updateSelectionRing() {
        // 平时无边框，选中时才有强调色描边（与照片一致）
        let show = isSelected && !suppressSelectionRing
        view.layer?.borderWidth = show ? 3 : 0
        view.layer?.borderColor = show
            ? NSColor.controlAccentColor.cgColor
            : NSColor.clear.cgColor
    }

    /// 绑定素材。inUse = 是否正被某块屏使用。
    func configure(path: String, title: String, originalName: String, kind: MediaKind, inUse: Bool) {
        // 卡片尺寸会随窗口缩放变化，缩略图高度必须同步，否则卡片会被压扁/拉伸
        thumbHeightConstraint?.constant = Self.thumbHeight
        // 填充模式也必须在这里同步。
        //
        // 之前只在 refreshCardSize() 里设，而切换样式时只刷新了 visibleCards()——
        // 之后滚动出现的卡片、以及 reloadData 复用的卡片都没有设值，
        // 表现就是「有的图是正方形、有的还按原比例显示」。
        thumbView.fillsSquare = Self.fillsSquare
        thumbView.cornerRadius = Self.fillsSquare ? 2 : 8
        nameLabel.isHidden = !Self.showsFileNames
        representedPath = path
        nameLabel.stringValue = title
        badge.isHidden = (kind != .video)
        inUseDot.isHidden = !inUse
        updateSelectionRing()
        // 位置依赖图片比例与最终布局尺寸，延后一帧再算
        DispatchQueue.main.async { [weak self] in
            self?.refreshBadgePositions()
        }

        // 悬停提示：改名后原始文件名在界面上就看不到了，
        // 这里补回来，方便对照 Finder 里的文件。
        var tip = title
        if title != originalName {
            tip += "\n" + L10n.t("tip.originalFile") + originalName
        }
        tip += "\n" + kind.label
        if inUse { tip += " · " + L10n.t("tip.inUse") }
        if !FileManager.default.fileExists(atPath: path) {
            tip += "\n" + L10n.t("tip.missing")
        }
        view.toolTip = tip

        guard FileManager.default.fileExists(atPath: path) else {
            thumbView.image = Self.placeholder(symbol: "questionmark.square.dashed")
            nameLabel.textColor = .systemRed
            badge.isHidden = true
            return
        }
        nameLabel.textColor = .secondaryLabelColor

        if let cached = ThumbnailStore.shared.cachedImage(for: path) {
            thumbView.image = NSImage(cgImage: cached,
                                      size: NSSize(width: cached.width, height: cached.height))
        } else {
            thumbView.image = nil
        }

        ThumbnailStore.shared.thumbnail(for: path) { [weak self] image in
            // 异步回来时卡片可能已被复用到别的素材上，路径不匹配就丢弃
            guard let self, self.representedPath == path else { return }
            guard let image else {
                self.thumbView.image = Self.placeholder(symbol: "exclamationmark.triangle")
                return
            }
            self.thumbView.image = NSImage(cgImage: image,
                                           size: NSSize(width: image.width, height: image.height))
        }
    }

    private static func placeholder(symbol: String) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
    }

    /// 卡片尺寸变化后重新设定缩略图高度（由 ThumbnailGrid 调用）
    func refreshCardSize() {
        thumbHeightConstraint?.constant = Self.thumbHeight
        // 填充模式下圆角要收小：填满的正方形配 8pt 圆角像被切了角
        let fill = ThumbnailItem.fillsSquare
        thumbView.fillsSquare = fill
        thumbView.cornerRadius = fill ? 2 : 8
        view.needsLayout = true
    }

    /// 建立并保存缩略图高度约束，返回它供 NSLayoutConstraint.activate 使用
    private func thumbHeightConstraintSetup(_ v: NSView) -> NSLayoutConstraint {
        let c = thumbView.heightAnchor.constraint(equalToConstant: Self.thumbHeight)
        thumbHeightConstraint = c
        return c
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        // 布局期间不要直接改 frame：这里只标记脏，
        // 真正的定位留到下一轮 runloop，避免在 layout 中再次触发布局
        guard !badgeNeedsLayout else { return }
        badgeNeedsLayout = true
        DispatchQueue.main.async { [weak self] in
            self?.badgeNeedsLayout = false
            self?.refreshBadgePositions()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        representedPath = nil
        thumbView.image = nil
        nameLabel.stringValue = ""
        nameLabel.textColor = .secondaryLabelColor
        badge.isHidden = true
        inUseDot.isHidden = true
        isSelected = false
    }
}

// MARK: - 网格容器

final class ThumbnailGrid: NSView {

    /// 用户点击某个卡片（只上报路径，是否应用由调用方决定）
    var onSelect: ((String) -> Void)?
    /// 用户右键卡片（用于重命名菜单）
    var onContextMenu: ((String, NSView) -> NSMenu?)?
    /// 用户右键空白处（库级操作：刷新 / 添加 / 在访达显示）
    var onBlankContextMenu: ((NSView) -> NSMenu?)?
    /// 用户双击卡片（进入重命名）
    var onDoubleClick: ((String) -> Void)?

    /// 每页容量由外部按可用空间设定
    private(set) var columns = 4
    private(set) var rows = 3
    private var page = 0
    private var collectionScrollView: NSScrollView?
    private var topFadeMask: CAGradientLayer?

    private var allItems: [LibraryItem] = []
    private var inUsePaths: Set<String> = []
    private var pageItems: [LibraryItem] = []

    private let scroll = NSScrollView()

    /// 右键：落在卡片上由 CardView 自己处理；落到空白处时弹出库级菜单。
    ///
    /// NSCollectionView 自己会吞掉空白区的右键，所以要在网格容器这一层接。
    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        // 命中卡片就让卡片处理，避免两边都弹菜单
        if let hit = hitTest(pt), hit !== self {
            var v: NSView? = hit
            while let cur = v {
                if cur is CardView { return nil }
                if cur === self { break }
                v = cur.superview
            }
        }
        return onBlankContextMenu?(self)
    }
    private let collection = NSCollectionView()
    private let pager = NSStackView()
    private let prevButton = NSButton(title: "‹", target: nil, action: nil)
    private let nextButton = NSButton(title: "›", target: nil, action: nil)
    private let pageLabel = NSTextField(labelWithString: "")
    private var suppressCallback = false

    /// 当前卡片宽度（供外部在重排前记录旧尺寸）
    var currentCardWidth: CGFloat { ThumbnailItem.cardSize.width }


    /// 缩放时钉住视野里的参考点（照片 App 的做法）。
    func captureAnchor(firstCorner: Bool = true) -> (path: String, offset: NSPoint)? {
        let all = collection.visibleItems()
            .compactMap { $0 as? ThumbnailItem }
            .sorted { $0.view.frame.minY == $1.view.frame.minY
                ? $0.view.frame.minX < $1.view.frame.minX
                : $0.view.frame.minY < $1.view.frame.minY }
        guard let target = firstCorner ? all.first : all.last,
              let path = target.representedPath else { return nil }
        let inDoc = target.view.frame.origin
        let visible = scroll.contentView.bounds.origin
        return (path, NSPoint(x: inDoc.x - visible.x, y: inDoc.y - visible.y))
    }

    func restoreAnchor(_ anchor: (path: String, offset: NSPoint)) {
        guard let item = collection.visibleItems()
            .compactMap({ $0 as? ThumbnailItem })
            .first(where: { $0.representedPath == anchor.path }) else { return }
        let inDoc = item.view.frame.origin
        scroll.contentView.scroll(to: NSPoint(x: inDoc.x - anchor.offset.x,
                                              y: inDoc.y - anchor.offset.y))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }


    private func setup() {
        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.itemSize = ThumbnailItem.cardSize
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 12
        // 照片是通铺布局：左右几乎不留边，右侧只给滚动条让一点
        layout.sectionInset = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 16)

        collection.collectionViewLayout = layout
        collection.register(ThumbnailItem.self,
                            forItemWithIdentifier: ThumbnailItem.identifier)
        collection.isSelectable = true
        collection.allowsMultipleSelection = false
        collection.backgroundColors = [.clear]
        collection.dataSource = self
        collection.delegate = self
        collection.translatesAutoresizingMaskIntoConstraints = false

        scroll.documentView = collection
        // 窗口太小时 25 个排不下一屏，需要滚动条
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        // 分页条
        prevButton.bezelStyle = .rounded
        prevButton.controlSize = .small
        prevButton.target = self
        prevButton.action = #selector(goPrev)
        nextButton.bezelStyle = .rounded
        nextButton.controlSize = .small
        nextButton.target = self
        nextButton.action = #selector(goNext)
        pageLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        pageLabel.textColor = .secondaryLabelColor
        pageLabel.alignment = .center

        pager.orientation = .horizontal
        pager.spacing = 8
        pager.alignment = .centerY
        pager.translatesAutoresizingMaskIntoConstraints = false
        pager.addArrangedSubview(prevButton)
        pager.addArrangedSubview(pageLabel)
        pager.addArrangedSubview(nextButton)
        addSubview(pager)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            // 左缘外扩 5pt：抵消卡片自身的 2pt 内边距与视觉留白，
            // 让第一列卡片与右栏内容的左边线对齐。
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -10),
            // 右缘外扩 8pt：overlay 滚动条自带内缩，
            // 外扩以抵消它，让滚动条与另两栏处于同一视觉列。
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 8),

            // 分页已取消：图库直接铺到底，不再给分页条留位
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            collection.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            collection.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            // 高度不在这里约束：NSCollectionView 作为 documentView 时，
            // Auto Layout 无法从内容推导出高度。改为在 updateCollectionHeight()
            // 里按「行数 × 行高 + 间距」手动设置 frame，这样超出可视区就能滚动。
        ])
        collectionScrollView = scroll
    }

    // MARK: 对外接口

    /// 设置每页行列数（由外部按可用高度决定）
    /// 网格固定为 4 列 × 5 行；这里按可用空间算出能让它们都放下的最大卡片尺寸。
    /// 取「宽度均分」与「高度均分」中较小的那个，保证两个方向都不溢出。
    /// 按可用宽度与列数算出卡片尺寸。
    /// 宽度必须精确等于「可用宽 / 列数」：NSCollectionViewFlowLayout 只要一行塞得下
    /// 就会多塞，卡片稍窄就会出现比设定更多的列（实测出现过 5 列、7 列）。
    /// 顶部渐隐：让滚到上方的内容淡出到透明。
    ///
    /// 这是替代「顶栏模糊」的正确做法 —— NSVisualEffectView 采不到
    /// 同级兄弟视图的内容（顶栏与图库是兄弟，玻璃只能模糊自己的子视图），
    /// 所以顶栏怎么设都糊不到图库。让图库自己在顶部渐隐更可靠。
    func setTopFade(height: CGFloat) {
        guard height > 0 else { return }
        scroll.wantsLayer = true
        let mask = CAGradientLayer()
        mask.colors = [
            NSColor.clear.cgColor,          // 顶部完全透明（淡出）
            NSColor.black.cgColor,          // 往下到不透明
        ]
        mask.locations = [0.0, 1.0]
        // 换算成整条滚动区的比例
        let total = max(1, scroll.bounds.height)
        let ratio = min(1.0, height / total)
        mask.locations = [NSNumber(value: 0.0), NSNumber(value: ratio)]
        mask.startPoint = CGPoint(x: 0.5, y: 1.0)   // 上
        mask.endPoint = CGPoint(x: 0.5, y: 1.0 - ratio)
        self.topFadeMask = mask
        scroll.layer?.mask = mask
        syncTopFadeMask()
    }

    /// CAGradientLayer 不会跟随视图尺寸，需手动同步
    func syncTopFadeMask() {
        guard let mask = topFadeMask else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = scroll.bounds
        CATransaction.commit()
    }

    /// 设置内容顶部内边距。
    ///
    /// 图库现在从面板顶端开始（图片能滚到顶部渐变模糊层下方），
    /// 但初始位置要避开那层，否则第一行会被模糊遮住。
    /// 切换是否显示文件名。隐藏时缩略图占满卡片高度，需重排。
    func setShowsFileNames(_ show: Bool) {
        ThumbnailItem.showsFileNames = show
        // 已有卡片立即更新
        for item in collection.visibleItems() {
            (item as? ThumbnailItem)?.refreshCardSize()
        }
        collection.reloadData()
    }

    /// 当前可见的卡片（用于批量刷新样式）
    func visibleCards() -> [ThumbnailItem] {
        collection.visibleItems().compactMap { $0 as? ThumbnailItem }
    }

    /// 样式切换后重绘所有卡片（圆角与填充模式都变了）
    func reloadFilteredStyle() {
        collection.reloadData()
    }

    func setTopContentInset(_ inset: CGFloat) {
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: inset, left: 0, bottom: 0, right: 0)
    }

    /// 网格真正可用的宽度（集合视图的实际宽度）。
    /// 用它而不是从窗口尺寸反推：后者是估算，窗口缩放时会与真实宽度
    /// 有几像素偏差，导致 FlowLayout 时而塞得下 5 列、时而只剩 4 列 ——
    /// 也就是用户看到的「4 列 5 列来回跳」。
    var availableGridWidth: CGFloat {
        // 以 scroll 的可视宽度为准：它由 Auto Layout 驱动，布局完成即有正确值；
        // collection.frame 是手动设置的，启动早期可能是初值（很小），
        // 拿它算列宽会得出「一行只放得下 3 个」的结果 —— 这正是
        // 「启动三列、缩放一下变五列」的根因。
        let w = scroll.contentView.bounds.width
        return w > 0 ? w : bounds.width
    }

    func applyCardSize(availableWidth: CGFloat,
                       columns: Int,
                       anchor: (path: String, offset: NSPoint)? = nil,
                       oldCardWidth: CGFloat = 0) {
        guard columns > 0, availableWidth > 0 else { return }
        // 必须与 setGrid 里的 minimumInteritemSpacing / sectionInset 保持一致，
        // 否则算出来的卡片偏宽，一行塞不下第 5 个，实测只显示 4 列。
        let spacing: CGFloat = 10          // = layout.minimumInteritemSpacing
        let insetW: CGFloat = 20           // = sectionInset.left(4) + right(16)
        // 卡片宽度**必须**精确等于「可用宽 / 列数」。
        //
        // FlowLayout 的判据是「这一行还塞得下吗」：卡片比这个值小一点点，
        // 它就会把下一张也塞进同一行，于是设置的 5 列渲染成 6 列、7 列。
        // 之前 clamp 到 max(44, ...) 并 floor，窄窗口下算出的宽度被压小，
        // 正好触发这个行为 —— 这就是「拉伸窗口列数会自己变」的根因。
        //
        // 现在只做两种保护：
        // 1. 不减那 1pt 误差余量（减了反而让卡片偏小）；
        // 2. 不设下限——列数由用户决定，卡片就该等比缩放。
        // floor 是必须的：可用宽/列数通常是无限小数（如 213.3333），
        // FlowLayout 会用这个浮点值判定「塞不塞得下」，多出的 0.0001pt
        // 累积后足够让它再塞一张 —— 这正是列数自己变多的另一个来源。
        // 向下取整到整数点，保证一行的总宽**严格小于**可用宽。
        let usable = availableWidth - insetW - spacing * CGFloat(columns - 1)
        let w = floor(usable / CGFloat(columns))
        let clamped = max(10, min(400, w))
        // 卡片高度 = 缩略图方块高度 + 名字行 + 间距。
        // 缩略图现在由 width==height 约束保持正方形，卡片高度必须预留名字那一行，
        // 否则名字会被挤掉或盖住图片；不显示名字时整张卡片就是一个方块。
        let thumbSide = clamped - 4          // 缩略图左右各内缩 2pt
        let nameBand: CGFloat = ThumbnailItem.showsFileNames ? 16 : 0
        let newSize = NSSize(width: clamped,
                             height: round(thumbSide + 4 + nameBand))

        // 不要在这里做「尺寸没变就提前返回」的优化。
        //
        // 那个早退正是「点了加减号，缩略图尺寸乱掉、要缩放一次窗口才恢复」的根因：
        // setGrid() 重建 FlowLayout 时会用 **旧的** ThumbnailItem.cardSize 当 itemSize，
        // 于是这里比较「新旧宽度」时两者相同 → 直接 return，
        // 新列数对应的卡片尺寸从未写进 layout。
        // 手动缩放一次窗口之所以能恢复，是因为窗口宽度变了、可用宽变了，
        // 才会走到下一轮真正执行这一段。
        //
        // 尺寸计算本身很便宜（几次浮点运算），无条件应用即可。
        ThumbnailItem.cardSize = newSize
        // 卡片变大后，缩略图要按新尺寸重新解码，否则会被放大得发糊。
        let scale = window?.backingScaleFactor ?? 2
        ThumbnailStore.updateDecodeSize(cardWidth: newSize.width, scale: scale)
        if let layout = collection.collectionViewLayout as? NSCollectionViewFlowLayout {
            layout.itemSize = newSize
            // 同时校正间距：两者必须与算宽度时用的参数一致，
            // 否则 FlowLayout 会按旧间距排出比预期少的列数。
            layout.minimumInteritemSpacing = 10
            layout.minimumLineSpacing = 12
            layout.sectionInset = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 16)
            layout.invalidateLayout()
            collection.collectionViewLayout = layout
        }
        // 顺序很关键：
        // 1) 先把新尺寸写进 layout（上面已做）
        // 2) 再重算文档高度（用新的 cardSize）
        // 3) 最后重排并刷新卡片
        //
        // 之前把 updateCollectionHeight 放在 reloadData 之后，且 reloadData 之后
        // 立刻遍历 visibleItems —— 此时集合视图尚未重建、visibleItems 为空，
        // refreshCardSize 一个都没调到，卡片仍按旧尺寸绘制，
        // 表现就是「比例错乱、有的大有的小」，缩放一次窗口才恢复。
        updateCollectionHeight()
        // 不要在这里 reloadData。
        //
        // reloadData 会销毁并重建全部 item，动画期间每一帧都重建一次就是
        // 「拖动左右栏或收起左栏时缩略图疯狂闪烁」的来源。
        // 卡片尺寸变化只需让布局失效并刷新已有卡片即可，
        // 尺寸本身是约束驱动的，item 不必重建。
        collection.collectionViewLayout?.invalidateLayout()
        for case let item as ThumbnailItem in collection.visibleItems() {
            item.refreshCardSize()
        }
        collection.layoutSubtreeIfNeeded()

        // 缩放过渡：**视野缩放**（与照片 App 一致）。
        //
        // 观感是相机推拉：整个视野从旧比例过渡到新比例，左上角固定不动 ——
        // 缩小视图时新内容从左上长出来，放大视图时内容向右下收拢。
        //
        // 变换必须加在 **scroll（视口）** 的图层上，不能加在 collection 上：
        // collection 是滚动文档视图，bounds 是整篇文档高度（可能上万点），
        // 以它为中心缩放会把内容甩出可视区 —— 这正是前几轮失败的原因。
        // scroll 的 bounds 就是视口尺寸，缩放它才是「视野缩放」。
        guard let anchor else { return }
        let fromScale = oldCardWidth > 0 ? oldCardWidth / max(newSize.width, 1) : 1
        guard abs(fromScale - 1.0) > 0.005 else { return }
        scroll.wantsLayer = true
        guard let layer = scroll.layer else { return }
        layer.masksToBounds = true

        // 先滚回锚点，让参考卡片回到原视口位置
        if let item = collection.visibleItems()
            .compactMap({ $0 as? ThumbnailItem })
            .first(where: { $0.representedPath == anchor.path }) {
            let inDoc = item.view.frame.origin
            scroll.contentView.scroll(to: NSPoint(x: inDoc.x - anchor.offset.x,
                                                  y: inDoc.y - anchor.offset.y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }

        // 以默认锚点（中心）缩放 s 时，左上角会位移 (1-s)(-W/2, +H/2)，
        // 补偿这段平移即可让左上角固定不动。
        let vw = layer.bounds.width, vh = layer.bounds.height
        guard vw > 1, vh > 1 else { return }
        let tx = (1 - fromScale) * (-vw / 2)
        let ty = (1 - fromScale) * (vh / 2)
        let from = CATransform3DConcat(CATransform3DMakeTranslation(tx, ty, 0),
                                       CATransform3DMakeScale(fromScale, fromScale, 1))

        let anim = CABasicAnimation(keyPath: "transform")
        anim.fromValue = NSValue(caTransform3D: from)
        anim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        anim.duration = Settings.paneAnimationDuration
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(anim, forKey: "viewportZoom")
    }

    func setGrid(columns: Int, rows: Int) {
        let newCols = max(1, columns)
        let newRows = max(1, rows)
        let changed = (newCols != self.columns || newRows != self.rows)
        self.columns = newCols
        self.rows = newRows

        let layout = NSCollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.itemSize = ThumbnailItem.cardSize
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 12
        // 照片是通铺布局：左右几乎不留边，右侧只给滚动条让一点
        layout.sectionInset = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 16)
        collection.collectionViewLayout = layout

        // 行列数变了，每页能装的数量就变了，必须重新切片。
        // 否则 pageItems 还是按旧容量切的（例如原来 1x4 切出 4 项，
        // 换成 3x4 后仍只显示 4 项），而 pageCount 已按新容量算出 1，
        // 页码又停在 0，下一页按钮直接失效。实测就是这样。
        if changed && !allItems.isEmpty {
            clampPage()
            refreshPage()
        }
    }

    /// 把 page 夹到合法范围内（容量或素材数变化后可能越界）
    private func clampPage() {
        page = min(max(0, page), max(0, pageCount - 1))
    }

    func reload(_ items: [LibraryItem],
                inUse: Set<String>,
                selectedPath: String?,
                resetPage: Bool = false) {
        // 只比数量与首尾项：完整比较要建两个 300+ 元素的数组，
        // 而过滤/增删必然改变数量，首尾抽样足以识别排序变化。
        let contentChanged = items.count != allItems.count
            || items.first?.path != allItems.first?.path
            || items.last?.path != allItems.last?.path
        allItems = items
        inUsePaths = inUse
        // 素材集合变了（搜索过滤、增删）就回到第 1 页，
        // 否则会停在一个已经不存在的页码上（实测出现过只剩 6 项却显示 2/2）。
        if resetPage || contentChanged { page = 0 }
        // 让当前选中项所在页成为可见页，避免「选中了但看不到」
        if let path = selectedPath,
           let idx = items.firstIndex(where: { $0.path == path }) {
            page = min(idx / max(1, pageSize), max(0, pageCount - 1))
        }
        clampPage()
        refreshPage()
    }

    func select(path: String?, notify: Bool = false) {
        guard let path,
              let idx = pageItems.firstIndex(where: { $0.path == path }) else {
            // 没有可选项：只在确实有选中项时才清除，避免无谓的刷新
            if !collection.selectionIndexPaths.isEmpty {
                suppressCallback = true
                NSAnimationContext.beginGrouping()
                NSAnimationContext.current.duration = 0
                collection.deselectAll(nil)
                NSAnimationContext.endGrouping()
                suppressCallback = false
            }
            return
        }

        let target = IndexPath(item: idx, section: 0)
        // 已经是目标状态时什么都不做：点同一张卡片不应该触发任何重绘
        if collection.selectionIndexPaths == [target] {
            if notify { onSelect?(path) }
            return
        }

        // 关键：deselectAll + selectItems 会在同一帧内各触发一轮 isSelected 回调，
        // 视觉上就是「旧框消失 → 新框出现」的两段闪烁，看起来像反应慢。
        // 包进一次 duration=0 的动画分组，让两批更新合并成一次重绘。
        suppressCallback = true
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        collection.deselectAll(nil)
        collection.selectItems(at: Set([target]), scrollPosition: [])
        NSAnimationContext.endGrouping()
        suppressCallback = false

        if notify { onSelect?(path) }
    }

    /// 每页数量取自设置（默认 25）。与行列数解绑：窗口窄时行数更多，靠滚动查看。
    /// 不再分页：一页 = 全部素材。
    /// 有了分类之后，每个分类下的数量本就有限，翻页反而碍事；
    /// 连续滚动更接近照片 App 的浏览方式。
    var pageSize: Int { max(1, allItems.count) }

    var pageCount: Int {
        guard pageSize > 0, !allItems.isEmpty else { return 1 }
        return (allItems.count + pageSize - 1) / pageSize
    }

    /// 高度由行数决定：每行 92 + 间距 8，加边距与分页条
    func preferredHeight() -> CGFloat {
        let rowsH = CGFloat(rows) * (ThumbnailItem.cardSize.height + 8) + 8
        return rowsH + 28   // 分页条高度
    }

    // MARK: 内部分页

    /// 按当前行数与卡片尺寸设置 collection 高度，使其能滚动。
    /// documentView 交给 Auto Layout 处理高度在这条链上不可靠（实测滚不动），
    /// 所以直接设 frame。

    private func updateCollectionHeight() {
        guard let scroll = collectionScrollView else { return }
        // 诊断：内容高度 vs 可视高度
        let w = scroll.contentView.bounds.width
        guard w > 0 else { return }
        let visibleCount = pageItems.count
        let usedCols = max(1, columns)
        let usedRows = max(1, Int(ceil(Double(visibleCount) / Double(usedCols))))
        let rowH = ThumbnailItem.cardSize.height + 8
        let h = max(CGFloat(usedRows) * rowH + 8, scroll.contentView.bounds.height)
        collection.frame = NSRect(x: 0, y: 0, width: w, height: h)
    }

    private func refreshPage() {
        clampPage()
        let start = page * pageSize
        let end = min(start + pageSize, allItems.count)
        pageItems = start < end ? Array(allItems[start..<end]) : []
        collection.reloadData()
        updatePager()
        // 内容变了，高度也要跟着变（决定是否出现滚动条）
        DispatchQueue.main.async { [weak self] in
            self?.updateCollectionHeight()
        }
    }

    /// 网格几何变化后回调（供外部重算列宽）
    var onGeometryChange: (() -> Void)?

    /// 布局变化（窗口缩放 / 启动首次布局）后重新计算高度并通知外部
    override func layout() {
        super.layout()
        updateCollectionHeight()
        syncTopFadeMask()
        onGeometryChange?()
    }

    private func updatePager() {
        let total = pageCount
        pageLabel.stringValue = L10n.t("pager.summary", page + 1, total, allItems.count)
        prevButton.isEnabled = page > 0
        nextButton.isEnabled = page < total - 1
        // 只有一页时把整条分页器隐藏，避免占地方
        pager.isHidden = true   // 已改为连续滚动，分页条不再使用
    }

    @objc private func goPrev() {
        guard page > 0 else { return }
        page -= 1
        refreshPage()
    }

    @objc private func goNext() {
        guard page < pageCount - 1 else { return }
        page += 1
        refreshPage()
    }

    /// 仅用于测试/诊断：当前可见的条目数
    var visibleCount: Int { pageItems.count }
    var currentPageIndex: Int { page }
    var totalPages: Int { pageCount }
}

// MARK: - 数据源与代理

extension ThumbnailGrid: NSCollectionViewDataSource, NSCollectionViewDelegate {

    func collectionView(_ cv: NSCollectionView,
                        numberOfItemsInSection section: Int) -> Int {
        pageItems.count
    }

    func collectionView(_ cv: NSCollectionView,
                        itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = cv.makeItem(withIdentifier: ThumbnailItem.identifier,
                               for: indexPath) as! ThumbnailItem
        let entry = pageItems[indexPath.item]
        item.configure(path: entry.path,
                       title: entry.displayName,
                       originalName: entry.name,
                       kind: entry.kind,
                       inUse: inUsePaths.contains(entry.path))
        item.onSingleClick = { [weak self] p in self?.onSelect?(p) }
        item.onDoubleClick = { [weak self] p in self?.onDoubleClick?(p) }
        item.onContextMenu = { [weak self] p, v in self?.onContextMenu?(p, v) }
        return item
    }

    func collectionView(_ cv: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard !suppressCallback,
              let idx = indexPaths.first?.item,
              idx < pageItems.count else { return }
        onSelect?(pageItems[idx].path)
    }
}
