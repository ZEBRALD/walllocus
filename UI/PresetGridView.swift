import AppKit

/// 预设网格中的一张卡片：显示预设定名、涉及屏数与代表缩略图。
final class PresetCardView: NSView {
    var onClick: (() -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?
    private(set) var presetID: String = ""

    private let thumb = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let subLabel = NSTextField(labelWithString: "")
    private var trackingArea: NSTrackingArea?
    private var isSelected = false

    override init(frame: NSRect) {
        super.init(frame: frame)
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

        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 6
        thumb.layer?.masksToBounds = true
        thumb.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.05).cgColor
        thumb.translatesAutoresizingMaskIntoConstraints = false
        addSubview(thumb)

        nameLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nameLabel)

        subLabel.font = NSFont.systemFont(ofSize: 10)
        subLabel.textColor = .secondaryLabelColor
        subLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subLabel)

        NSLayoutConstraint.activate([
            thumb.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            thumb.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            thumb.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            thumb.heightAnchor.constraint(equalTo: thumb.widthAnchor, multiplier: 9.0/16.0),

            nameLabel.leadingAnchor.constraint(equalTo: thumb.leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: thumb.trailingAnchor),
            nameLabel.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 6),

            subLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            subLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),
            subLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 1),
            subLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
        ])
    }

    func configure(id: String, name: String, subtitle: String,
                   cover: NSImage?, selected: Bool) {
        presetID = id
        nameLabel.stringValue = name
        subLabel.stringValue = subtitle
        thumb.image = cover
        thumb.isHidden = cover == nil
        isSelected = selected
        layer?.borderColor = selected
            ? NSColor.controlAccentColor.cgColor
            : NSColor.white.withAlphaComponent(0.10).cgColor
        layer?.borderWidth = selected ? 2 : 1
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

    override func rightMouseUp(with event: NSEvent) {
        onContextMenu?(event)
    }
}
