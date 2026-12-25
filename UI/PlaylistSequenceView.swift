import AppKit

// ============================================================
//  PlaylistSequenceView — 中栏的播放列表序列画布
//
//  照罗技 G HUB 宏编辑器的交互模型做：序列是一条横向时间轴，
//  每张卡 = 一张壁纸 + 它自己的停留秒数，卡片之间用箭头表示流转方向。
//
//  与旧 PlaylistEditorWindow（双栏表格 + → 按钮）的区别：
//  表格逼你先想清楚再填，画布让你先堆起来再微调 ——
//  间隔直接写在卡片上，而不是藏在底部一个跟内容无关的输入框里。
// ============================================================

/// 序列里的一张卡：缩略图 + 文件名 + 停留秒数胶囊。
final class PlaylistItemCard: NSView {

    /// 点卡片主体（选中）
    var onClick: (() -> Void)?
    /// 点间隔胶囊（改这一条的停留秒数）
    var onIntervalClick: (() -> Void)?
    /// 右键卡片
    var onContextMenu: ((NSEvent) -> Void)?

    private(set) var path: String = ""
    private(set) var index: Int = 0

    private let thumb = RoundedImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let pill = NSView()
    private let pillLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isSelected = false
    private var isHovered = false
    /// 这一条是否用了「单张覆盖」而不是全局间隔
    private var hasOwnInterval = false

    static let cardWidth: CGFloat = 148
    /// 8 上内边 + 112 缩略图 + 4 + 14 文件名 + 4 + 18 胶囊 + 8 下内边。
    /// 之前给 152，胶囊被卡片底边裁掉一半（「30 秒」只露出上半）。
    static let cardHeight: CGFloat = 168
    private static let thumbSide: CGFloat = 112

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }
    // 本项目纯代码构建，不会走 coder 路径。用 super.init(coder:) 而非
    // super.init(frame:)：后者在 required init 里访问 self.frame 会编译报错。
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 10

        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        thumb.cornerRadius = 8
        thumb.layer?.masksToBounds = true
        thumb.translatesAutoresizingMaskIntoConstraints = false
        addSubview(thumb)

        nameLabel.font = NSFont.systemFont(ofSize: 10)
        nameLabel.textColor = .secondaryLabelColor
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.maximumNumberOfLines = 1
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        // 间隔胶囊：照 G HUB 的「数值 + 单位」样式。
        // 用默认间隔时是灰的，改成自己的值后变强调色 —— 一眼看出哪些条被覆盖过。
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 9
        pill.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pill)

        pillLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        pillLabel.alignment = .center
        pillLabel.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(pillLabel)

        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            thumb.centerXAnchor.constraint(equalTo: centerXAnchor),
            thumb.widthAnchor.constraint(equalToConstant: Self.thumbSide),
            thumb.heightAnchor.constraint(equalToConstant: Self.thumbSide),

            nameLabel.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),

            pill.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 4),
            pill.centerXAnchor.constraint(equalTo: centerXAnchor),
            pill.heightAnchor.constraint(equalToConstant: 18),
            pill.widthAnchor.constraint(greaterThanOrEqualToConstant: 52),

            pillLabel.centerXAnchor.constraint(equalTo: pill.centerXAnchor),
            pillLabel.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            pillLabel.leadingAnchor.constraint(greaterThanOrEqualTo: pill.leadingAnchor, constant: 8),
            pillLabel.trailingAnchor.constraint(lessThanOrEqualTo: pill.trailingAnchor, constant: -8),
        ])
    }

    func configure(path: String, index: Int, title: String,
                   interval: Double, hasOwnInterval: Bool,
                   selected: Bool, image: NSImage?) {
        self.path = path
        self.index = index
        nameLabel.stringValue = title
        thumb.image = image
        self.hasOwnInterval = hasOwnInterval
        pillLabel.stringValue = L10n.t("seq.seconds", Int(interval))
        applyColors(selected: selected)
    }

    private func applyColors(selected: Bool) {
        isSelected = selected
        layer?.backgroundColor = (selected
            ? NSColor.controlAccentColor.withAlphaComponent(0.16)
            : NSColor.white.withAlphaComponent(isHovered ? 0.10 : 0.06)).cgColor
        layer?.borderWidth = selected ? 2 : 1
        layer?.borderColor = (selected
            ? NSColor.controlAccentColor
            : NSColor.white.withAlphaComponent(0.10)).cgColor
        // 胶囊：覆盖值用强调色，默认值用灰 —— 这是「哪些条被单独改过」的判据
        pill.layer?.backgroundColor = (hasOwnInterval
            ? NSColor.controlAccentColor.withAlphaComponent(0.85)
            : NSColor.white.withAlphaComponent(0.12)).cgColor
        pillLabel.textColor = hasOwnInterval ? .white : .secondaryLabelColor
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
        isHovered = true
        guard !isSelected else { return }
        applyColors(selected: false)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        guard !isSelected else { return }
        applyColors(selected: false)
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p) else { return }
        // 落在胶囊上就是改间隔，落在别处是选中这一条
        if pill.frame.contains(p) {
            onIntervalClick?()
        } else {
            onClick?()
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        onContextMenu?(event)
    }
}

/// 卡片之间的连接箭头（照 G HUB 的流转标记）。
final class SequenceArrowView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width, h = bounds.height
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 0, y: h / 2))
        path.line(to: NSPoint(x: w - 7, y: h / 2))
        path.lineWidth = 1.2
        NSColor.white.withAlphaComponent(0.28).setStroke()
        path.stroke()

        let head = NSBezierPath()
        head.move(to: NSPoint(x: w - 8, y: h / 2 - 4))
        head.line(to: NSPoint(x: w, y: h / 2))
        head.line(to: NSPoint(x: w - 8, y: h / 2 + 4))
        head.close()
        NSColor.white.withAlphaComponent(0.40).setFill()
        head.fill()
    }
}

// ============================================================
//  PlaylistSequenceView — 序列画布容器
//
//  横向流式：卡片从左到右排，宽度不够时换行。拖拽重排用手势而不是
//  NSDraggingDestination —— 后者只对窗口的直接 contentView 可靠，
//  降级成子视图后拖入拖出全部静默失效（项目记忆里已踩过 5 轮）。
// ============================================================
final class PlaylistSequenceView: NSView {

    /// 选中某一条
    var onSelect: ((Int) -> Void)?
    /// 点某条的间隔胶囊（要改单张间隔）
    var onEditInterval: ((Int) -> Void)?
    /// 点「+」加素材
    var onAdd: (() -> Void)?
    /// 右键某条
    var onContextMenu: ((Int, NSEvent) -> Void)?
    /// 拖拽重排完成：(从, 到)
    var onMove: ((Int, Int) -> Void)?

    private var playlist: Playlist?
    private var cards: [PlaylistItemCard] = []
    private var arrows: [SequenceArrowView] = []
    private let addButton = NSButton()
    private let titleLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "")
    private(set) var selectedIndex: Int = -1

    /// 拖拽状态
    private var draggingCard: PlaylistItemCard?
    private var draggingOrigin: NSPoint = .zero
    private var draggingGhost: NSView?
    /// 「这一轮交互是否发生过拖动」—— 必须每次交互结束显式清零，
    /// 否则拖过一次后所有点击都会被手势吞掉（项目记忆里的坑）。
    private var moved = false

    private let inset: CGFloat = 20
    private let gap: CGFloat = 34     // 卡片间距，留给箭头
    private let rowGap: CGFloat = 16

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }
    // 本项目纯代码构建，不会走 coder 路径。用 super.init(coder:) 而非
    // super.init(frame:)：后者在 required init 里访问 self.frame 会编译报错。
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        emptyLabel.font = NSFont.systemFont(ofSize: 12)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        addSubview(emptyLabel)

        // 独立文件里拿不到 main.swift 的 CircleGlassButton（编译顺序不保证可见），
        // 这里用 NSButton 自绘一个同尺寸的圆底加号。
        addButton.title = "+"
        addButton.bezelStyle = .regularSquare
        addButton.isBordered = false
        addButton.wantsLayer = true
        addButton.layer?.cornerRadius = 20
        addButton.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        addButton.layer?.borderWidth = 1
        addButton.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        addButton.font = NSFont.systemFont(ofSize: 22, weight: .light)
        addButton.contentTintColor = .labelColor
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.target = self
        addButton.action = #selector(addTapped)
        addButton.toolTip = L10n.t("seq.add")
        addSubview(addButton)
    }

    @objc private func addTapped() { onAdd?() }

    /// 重建序列。imageProvider 由外部给（走 ThumbnailStore，避免这里依赖 main.swift）。
    func reload(_ list: Playlist, selected: Int,
                imageProvider: (String) -> NSImage?) {
        playlist = list
        selectedIndex = selected

        for c in cards { c.removeFromSuperview() }
        for a in arrows { a.removeFromSuperview() }
        cards.removeAll()
        arrows.removeAll()

        titleLabel.stringValue = L10n.t("seq.title", list.name, list.items.count)

        for (i, path) in list.items.enumerated() {
            let card = PlaylistItemCard(frame: .zero)
            card.translatesAutoresizingMaskIntoConstraints = true
            let title = state_displayName(path)
            let hasOwn = i < list.itemIntervals.count && list.itemIntervals[i] != nil
            card.configure(path: path,
                            index: i,
                            title: title,
                            interval: list.interval(at: i),
                            hasOwnInterval: hasOwn,
                            selected: i == selected,
                            image: imageProvider(path))
            card.onClick = { [weak self] in self?.onSelect?(i) }
            card.onIntervalClick = { [weak self] in self?.onEditInterval?(i) }
            card.onContextMenu = { [weak self] ev in self?.onContextMenu?(i, ev) }
            // 拖拽重排：每个卡片自带 pan 手势，位置由 layout 按内容算，
            // 所以不需要「按下标反查」这类会错位的映射。
            let pan = NSPanGestureRecognizer(target: self,
                                            action: #selector(handlePan(_:)))
            card.addGestureRecognizer(pan)
            addSubview(card)
            cards.append(card)

            if i < list.items.count - 1 {
                let arrow = SequenceArrowView(frame: .zero)
                arrow.translatesAutoresizingMaskIntoConstraints = true
                addSubview(arrow)
                arrows.append(arrow)
            }
        }

        emptyLabel.stringValue = L10n.t("seq.empty")
        emptyLabel.isHidden = !list.items.isEmpty

        layoutSequence()
    }

    /// 文件名兜底：这里拿不到 LibraryItem（不依赖 main.swift），用路径末段。
    private func state_displayName(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }

    override func layout() {
        super.layout()
        layoutSequence()
    }

    /// 横向流式排布：卡片等宽，宽度不够时换行；箭头画在卡片之间的空隙里。
    func layoutSequence() {
        let w = bounds.width
        guard w > 1 else { return }

        titleLabel.frame = NSRect(x: inset, y: 8,
                                  width: max(40, w - inset * 2), height: 18)
        emptyLabel.frame = NSRect(x: inset, y: 44,
                                  width: max(40, w - inset * 2), height: 16)

        let cw = PlaylistItemCard.cardWidth
        let ch = PlaylistItemCard.cardHeight
        let usable = max(cw, w - inset * 2)
        let perRow = max(1, Int((usable + gap) / (cw + gap)))

        var y: CGFloat = 36
        for (i, card) in cards.enumerated() {
            let row = i / perRow
            let col = i % perRow
            let x = inset + CGFloat(col) * (cw + gap)
            let top = y + CGFloat(row) * (ch + rowGap)
            card.frame = NSRect(x: x, y: top, width: cw, height: ch)

            // 箭头：同一行内、且不是该行最后一张时才画
            if i < arrows.count {
                let arrow = arrows[i]
                let isRowEnd = (col == perRow - 1) || (i == cards.count - 1)
                arrow.isHidden = isRowEnd
                arrow.frame = NSRect(x: x + cw + 6,
                                      y: top + ch / 2 - 6,
                                      width: gap - 12, height: 12)
            }
        }

        // 「+」跟在最后一张卡后面；空列表时放在第一格
        let lastIdx = cards.count
        let row = lastIdx / perRow
        let col = lastIdx % perRow
        addButton.frame = NSRect(x: inset + CGFloat(col) * (cw + gap) + (cw - 40) / 2,
                                 y: y + CGFloat(row) * (ch + rowGap) + (ch - 40) / 2,
                                 width: 40, height: 40)

        let rows = max(1, Int((Double(cards.count) / Double(perRow)).rounded(.up)))
        let contentH = 36 + CGFloat(rows) * (ch + rowGap) + 8
        if abs(frame.height - contentH) > 0.5 {
            setFrameSize(NSSize(width: frame.width, height: contentH))
        }
    }

    /// 拖拽重排：跟踪阶段 1:1 跟手（ghost 直接跟位移，不加缓动），
    /// 松手时按 ghost 中心落在哪张卡上决定新位置。
    @objc private func handlePan(_ g: NSPanGestureRecognizer) {
        guard let card = g.view as? PlaylistItemCard,
              let idx = cards.firstIndex(where: { $0 === card }) else { return }

        switch g.state {
        case .began:
            draggingCard = card
            draggingOrigin = card.frame.origin
            moved = false
            let ghost = NSView(frame: card.frame)
            ghost.wantsLayer = true
            ghost.layer?.cornerRadius = 10
            ghost.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.28).cgColor
            ghost.layer?.borderWidth = 2
            ghost.layer?.borderColor = NSColor.controlAccentColor.cgColor
            addSubview(ghost)
            draggingGhost = ghost
        case .changed:
            guard let ghost = draggingGhost else { return }
            let t = g.translation(in: self)
            if abs(t.x) > 3 || abs(t.y) > 3 { moved = true }
            ghost.frame.origin = NSPoint(x: draggingOrigin.x + t.x,
                                        y: draggingOrigin.y + t.y)
        case .ended:
            defer {
                draggingGhost?.removeFromSuperview()
                draggingGhost = nil
                draggingCard = nil
                // 必须显式清零：拖过一次后不清会让后续点击全被吞
                moved = false
            }
            guard let ghost = draggingGhost, moved else { return }
            let center = NSPoint(x: ghost.frame.midX, y: ghost.frame.midY)
            var target = idx
            for (i, c) in cards.enumerated() where c.frame.contains(center) {
                target = i
                break
            }
            if target != idx { onMove?(idx, target) }
        case .cancelled, .failed:
            draggingGhost?.removeFromSuperview()
            draggingGhost = nil
            draggingCard = nil
            moved = false
        default:
            break
        }
    }
}
