import AppKit

/// 显示器缩略图：按该屏的真实宽高比裁剪显示壁纸。
///
/// 关键点：缩略图不能用「等比填充」了事 —— 竖屏显示器要显示成竖的，
/// 而且里面那张壁纸必须按右栏构图里设定的缩放/偏移来摆放，
/// 否则用户看到的画面与实际桌面上的不一致。
///
/// 复用了与真实渲染完全相同的 `Rendering.layerFrame`：
/// 两者算出来的矩形一致，缩略图才是「所见即所得」。
final class DisplayThumbView: NSView {

    var image: NSImage? { didSet { needsDisplay = true } }
    /// 该屏的真实像素尺寸（用于决定缩略图的宽高比）
    var screenSize: CGSize = .zero { didSet { needsDisplay = true } }
    /// 该屏当前的构图（缩放/偏移/模式）
    var adjustment: Adjustment = .default { didSet { needsDisplay = true } }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
        NSColor.white.withAlphaComponent(0.05).setFill()
        path.fill()

        guard let image, image.size.width > 1, image.size.height > 1,
              screenSize.width > 1, screenSize.height > 1 else { return }

        NSGraphicsContext.saveGraphicsState()
        path.addClip()

        // 先在「屏幕的原始像素坐标」里算出壁纸应该摆的位置，
        // 再整体缩放到 card 的绘制区域内 —— 这样构图数值的语义与真实一致。
        let screenRect = CGRect(origin: .zero, size: screenSize)
        let mediaRect = Rendering.layerFrame(bounds: screenRect,
                                             mediaSize: image.size,
                                             adjustment: adjustment)
        // 统一缩放系数：把屏幕像素映射到当前 bounds
        let sx = bounds.width / screenSize.width
        let sy = bounds.height / screenSize.height
        let drawRect = NSRect(x: bounds.minX + mediaRect.minX * sx,
                              y: bounds.minY + mediaRect.minY * sy,
                              width: mediaRect.width * sx,
                              height: mediaRect.height * sy)
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// 中栏的显示器卡片。
///
/// 左栏只保留纯导航（名称 + 状态点），分辨率、当前壁纸这类信息
/// 全部挪到这张卡片上 —— 左栏底部的信息框因此可以彻底消失，
/// 左栏变成纯粹的导航栏，与照片 App 的侧栏职责一致。
final class DisplayCardView: NSView {

    /// 点击卡片（切到该显示器）
    var onClick: (() -> Void)?
    /// 这张卡片代表的显示器 id。
    /// 拖拽排序时按它写回顺序，不依赖「卡片当前在 stack 里的下标」——
    /// 那个下标在拖拽过程中已经变过，用它映射会把顺序写错。
    private(set) var screenIdentifier: String = ""
    /// 该屏的真实像素尺寸（算缩略图宽高比与建议高度都要用）
    private(set) var screenSize: CGSize = .zero

    private let nameLabel = NSTextField(labelWithString: "")
    private let resLabel = NSTextField(labelWithString: "")
    private let statusDot = NSView()
    private let thumb = DisplayThumbView()
    private let emptyHint = NSTextField(labelWithString: "")
    private let mainBadge = NSTextField(labelWithString: "")

    private var trackingArea: NSTrackingArea?
    private var isSelected = false
    /// 缩略图区的宽高比约束（随屏幕朝向变化）
    private var thumbAspect: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor

        // 状态点：绿=在用 / 橙=暂停 / 灰=未设置
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 4
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(statusDot)

        nameLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        mainBadge.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        mainBadge.textColor = .secondaryLabelColor
        mainBadge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mainBadge)

        resLabel.font = NSFont.systemFont(ofSize: 11)
        resLabel.textColor = .secondaryLabelColor
        resLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(resLabel)

        thumb.wantsLayer = true
        thumb.translatesAutoresizingMaskIntoConstraints = false
        addSubview(thumb)

        emptyHint.font = NSFont.systemFont(ofSize: 11)
        emptyHint.textColor = .tertiaryLabelColor
        emptyHint.alignment = .center
        emptyHint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(emptyHint)

        NSLayoutConstraint.activate([
            statusDot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            statusDot.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            statusDot.widthAnchor.constraint(equalToConstant: 8),
            statusDot.heightAnchor.constraint(equalToConstant: 8),

            nameLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 8),
            nameLabel.centerYAnchor.constraint(equalTo: statusDot.centerYAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: mainBadge.leadingAnchor, constant: -6),

            mainBadge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            mainBadge.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),

            resLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            resLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            resLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),

            thumb.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            thumb.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            thumb.topAnchor.constraint(equalTo: resLabel.bottomAnchor, constant: 10),
            // 缩略图**贴顶不撑底**：高度由宽高比决定，
            // 卡片被拉高时（同一行里对齐到最高的那张）多余空间落到底部，
            // 而不是把缩略图往下推 —— 否则每张卡片的图都垂直居中了，
            // 看起来像「图片掉到卡片下半截」。
            thumb.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -14),

            emptyHint.centerXAnchor.constraint(equalTo: thumb.centerXAnchor),
            emptyHint.centerYAnchor.constraint(equalTo: thumb.centerYAnchor),
        ])
    }

    /// 配置卡片内容。
    func configure(identifier: String,
                   name: String,
                   screenSize: CGSize,
                   isMain: Bool,
                   status: DisplayStatus,
                   wallpaper: NSImage?,
                   adjustment: Adjustment,
                   selected: Bool) {
        screenIdentifier = identifier
        self.screenSize = screenSize
        nameLabel.stringValue = name
        resLabel.stringValue = "\(Int(screenSize.width))×\(Int(screenSize.height))"
        mainBadge.stringValue = isMain ? L10n.t("common.mainScreen") : ""
        mainBadge.isHidden = !isMain
        statusDot.layer?.backgroundColor = status.color.cgColor

        // 缩略图区按屏幕真实宽高比显示 ——
        // 竖屏（1080×1920）就该是竖的 9:16，不能统一成 16:9。
        thumbAspect?.isActive = false
        let ratio = screenSize.height > 1 && screenSize.width > 1
            ? screenSize.width / screenSize.height
            : 16.0 / 9.0
        let c = thumb.heightAnchor.constraint(equalTo: thumb.widthAnchor,
                                              multiplier: 1.0 / max(ratio, 0.01))
        c.isActive = true
        thumbAspect = c

        thumb.image = wallpaper
        thumb.screenSize = screenSize
        thumb.adjustment = adjustment
        thumb.isHidden = wallpaper == nil
        emptyHint.stringValue = wallpaper == nil ? L10n.t("display.noWallpaper") : ""
        emptyHint.isHidden = wallpaper != nil
        isSelected = selected
        updateAppearance()
    }


    /// 给定宽度时的建议高度。
    /// 缩略图按屏幕比例算高，加上标题区固定 46pt 与内边距。
    func preferredHeight(forWidth w: CGFloat) -> CGFloat {
        let contentW = max(1, w - 28)          // 左右各 14
        let ratio = screenSize.height > 1 && screenSize.width > 1
            ? screenSize.height / screenSize.width
            : 9.0 / 16.0
        let thumbH = contentW * ratio
        return 46 + thumbH + 14 + 10           // 标题区 + 缩略图 + 下边距 + 间隙
    }

    private func updateAppearance() {
        layer?.borderColor = isSelected
            ? NSColor.controlAccentColor.cgColor
            : NSColor.white.withAlphaComponent(0.10).cgColor
        layer?.borderWidth = isSelected ? 2 : 1
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds,
                               options: [.mouseEnteredAndExited, .activeInKeyWindow],
                               owner: self)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isSelected else { return }
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }

    /// 把卡片当前外观截成一张位图，供拖拽时做跟随光标的浮层。
    /// 用 CGWindowListCreateImage 裁切 —— layer.render / cacheDisplay
    /// 对 layer-backed 视图都抓不到像素（卡片里的缩略图本身就是 layer）。
    func snapshotImage() -> NSImage? {
        guard let window, bounds.width > 1, bounds.height > 1 else { return nil }
        let winNum = CGWindowID(window.windowNumber)
        guard let full = CGWindowListCreateImage(
            .null, .optionIncludingWindow, winNum,
            [.boundsIgnoreFraming, .nominalResolution]) else { return nil }

        let inWindow = convert(bounds, to: nil)
        guard let content = window.contentView else { return nil }
        let contentH = content.bounds.height
        let crop = CGRect(x: inWindow.minX,
                          y: contentH - inWindow.maxY,
                          width: inWindow.width,
                          height: inWindow.height)
        let sx = CGFloat(full.width) / max(content.bounds.width, 1)
        let sy = CGFloat(full.height) / max(contentH, 1)
        let px = CGRect(x: crop.minX * sx, y: crop.minY * sy,
                        width: crop.width * sx, height: crop.height * sy)
        guard let cg = full.cropping(to: px) else { return nil }
        return NSImage(cgImage: cg, size: bounds.size)
    }
}
