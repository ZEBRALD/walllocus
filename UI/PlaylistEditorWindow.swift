import AppKit

/// 播放列表编辑器：左侧素材库、右侧列表条目，可增删与上下移动。
///
/// 为什么不用 NSAlert + accessoryView：那只是个表单，放不下两个滚动列表，
/// 也没法做「点一下就加进去」的双栏交互。这里用独立窗口。
final class PlaylistEditorWindow: NSObject {
    private var window: NSWindow?
    private var leftTable: NSTableView?
    private var rightTable: NSTableView?

    private var library: [LibraryItem] = []
    private var items: [String] = []
    private var preset = Playlist(name: "")

    private var onSave: ((Playlist) -> Void)?

    override init() { super.init() }

    func present(playlist: Playlist,
                 library: [LibraryItem],
                 onSave: @escaping (Playlist) -> Void) {
        self.preset = playlist
        self.items = playlist.items
        self.library = library
        self.onSave = onSave

        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 460),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        w.title = L10n.t("playlist.edit")
        w.center()
        w.isReleasedWhenClosed = false

        let root = NSView(frame: w.contentLayoutRect)
        root.translatesAutoresizingMaskIntoConstraints = false

        // ── 左：素材库 ──
        let leftLabel = NSTextField(labelWithString: L10n.t("playlist.librarySide"))
        leftLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        leftLabel.textColor = .secondaryLabelColor
        leftLabel.translatesAutoresizingMaskIntoConstraints = false

        let lt = NSTableView()
        lt.headerView = nil
        lt.rowHeight = 32
        lt.allowsMultipleSelection = true
        let lc = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("lib"))
        lc.width = 300
        lt.addTableColumn(lc)
        lt.dataSource = self
        lt.delegate = self
        lt.target = self
        lt.doubleAction = #selector(addSelected)
        let lscroll = NSScrollView()
        lscroll.documentView = lt
        lscroll.hasVerticalScroller = true
        lscroll.borderType = .bezelBorder
        lscroll.translatesAutoresizingMaskIntoConstraints = false
        leftTable = lt

        // ── 中：加减按钮 ──
        let addBtn = NSButton(title: "→", target: self, action: #selector(addSelected))
        addBtn.bezelStyle = .roundRect
        addBtn.translatesAutoresizingMaskIntoConstraints = false
        let removeBtn = NSButton(title: "←", target: self, action: #selector(removeSelected))
        removeBtn.bezelStyle = .roundRect
        removeBtn.translatesAutoresizingMaskIntoConstraints = false

        // ── 右：列表条目 ──
        let rightLabel = NSTextField(labelWithString: L10n.t("playlist.orderSide"))
        rightLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        rightLabel.textColor = .secondaryLabelColor
        rightLabel.translatesAutoresizingMaskIntoConstraints = false

        let rt = NSTableView()
        rt.headerView = nil
        rt.rowHeight = 32
        rt.allowsMultipleSelection = true
        let rc = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        rc.width = 300
        rt.addTableColumn(rc)
        rt.dataSource = self
        rt.delegate = self
        let rscroll = NSScrollView()
        rscroll.documentView = rt
        rscroll.hasVerticalScroller = true
        rscroll.borderType = .bezelBorder
        rscroll.translatesAutoresizingMaskIntoConstraints = false
        rightTable = rt

        let upBtn = NSButton(title: "↑", target: self, action: #selector(moveUp))
        upBtn.bezelStyle = .roundRect
        upBtn.translatesAutoresizingMaskIntoConstraints = false
        let downBtn = NSButton(title: "↓", target: self, action: #selector(moveDown))
        downBtn.bezelStyle = .roundRect
        downBtn.translatesAutoresizingMaskIntoConstraints = false

        // ── 底部：参数 ──
        let interval = NSTextField(frame: .zero)
        interval.stringValue = "\(Int(preset.intervalSeconds))"
        interval.translatesAutoresizingMaskIntoConstraints = false
        interval.widthAnchor.constraint(equalToConstant: 56).isActive = true
        let intervalLabel = NSTextField(labelWithString: L10n.t("playlist.interval"))
        intervalLabel.translatesAutoresizingMaskIntoConstraints = false
        let modePopup = NSPopUpButton(frame: .zero)
        modePopup.addItems(withTitles: [L10n.t("playlist.byTimer"), L10n.t("playlist.onEnd")])
        modePopup.selectItem(at: preset.advanceMode == .timer ? 0 : 1)
        modePopup.translatesAutoresizingMaskIntoConstraints = false
        let loopBox = NSButton(checkboxWithTitle: L10n.t("playlist.loops"),
                               target: nil, action: nil)
        loopBox.state = preset.loops ? .on : .off
        loopBox.translatesAutoresizingMaskIntoConstraints = false
        let shuffleBox = NSButton(checkboxWithTitle: L10n.t("playlist.shuffle"),
                                  target: nil, action: nil)
        shuffleBox.state = preset.shuffles ? .on : .off
        shuffleBox.translatesAutoresizingMaskIntoConstraints = false

        let cancel = NSButton(title: L10n.t("common.cancel"), target: self,
                              action: #selector(cancelTapped))
        cancel.keyEquivalent = "\u{1b}"
        cancel.translatesAutoresizingMaskIntoConstraints = false
        let save = NSButton(title: L10n.t("common.ok"), target: self,
                            action: #selector(saveTapped))
        save.keyEquivalent = "\r"
        save.translatesAutoresizingMaskIntoConstraints = false

        for v in [leftLabel, lscroll, addBtn, removeBtn, rightLabel, rscroll,
                  upBtn, downBtn, intervalLabel, interval, modePopup,
                  loopBox, shuffleBox, cancel, save] {
            root.addSubview(v)
        }

        self.intervalField = interval
        self.modePopup = modePopup
        self.loopBox = loopBox
        self.shuffleBox = shuffleBox

        NSLayoutConstraint.activate([
            leftLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            leftLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),

            lscroll.topAnchor.constraint(equalTo: leftLabel.bottomAnchor, constant: 6),
            lscroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            lscroll.bottomAnchor.constraint(equalTo: intervalLabel.topAnchor, constant: -16),

            addBtn.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            addBtn.topAnchor.constraint(equalTo: lscroll.topAnchor, constant: 120),
            addBtn.widthAnchor.constraint(equalToConstant: 40),

            removeBtn.centerXAnchor.constraint(equalTo: addBtn.centerXAnchor),
            removeBtn.topAnchor.constraint(equalTo: addBtn.bottomAnchor, constant: 8),
            removeBtn.widthAnchor.constraint(equalToConstant: 40),

            rightLabel.topAnchor.constraint(equalTo: leftLabel.topAnchor),
            rightLabel.leadingAnchor.constraint(equalTo: rscroll.leadingAnchor),

            rscroll.topAnchor.constraint(equalTo: rightLabel.bottomAnchor, constant: 6),
            rscroll.leadingAnchor.constraint(equalTo: addBtn.trailingAnchor, constant: 16),
            rscroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            rscroll.bottomAnchor.constraint(equalTo: lscroll.bottomAnchor),

            upBtn.leadingAnchor.constraint(equalTo: rscroll.trailingAnchor, constant: 6),
            upBtn.topAnchor.constraint(equalTo: lscroll.topAnchor, constant: 120),
            downBtn.leadingAnchor.constraint(equalTo: upBtn.leadingAnchor),
            downBtn.topAnchor.constraint(equalTo: upBtn.bottomAnchor, constant: 8),

            // 左右两栏等宽
            lscroll.widthAnchor.constraint(equalTo: rscroll.widthAnchor),

            intervalLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            intervalLabel.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            interval.leadingAnchor.constraint(equalTo: intervalLabel.trailingAnchor, constant: 8),
            interval.centerYAnchor.constraint(equalTo: intervalLabel.centerYAnchor),
            modePopup.leadingAnchor.constraint(equalTo: interval.trailingAnchor, constant: 12),
            modePopup.centerYAnchor.constraint(equalTo: intervalLabel.centerYAnchor),
            loopBox.leadingAnchor.constraint(equalTo: modePopup.trailingAnchor, constant: 12),
            loopBox.centerYAnchor.constraint(equalTo: intervalLabel.centerYAnchor),
            shuffleBox.leadingAnchor.constraint(equalTo: loopBox.trailingAnchor, constant: 10),
            shuffleBox.centerYAnchor.constraint(equalTo: intervalLabel.centerYAnchor),

            save.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            save.centerYAnchor.constraint(equalTo: intervalLabel.centerYAnchor),
            cancel.trailingAnchor.constraint(equalTo: save.leadingAnchor, constant: -8),
            cancel.centerYAnchor.constraint(equalTo: intervalLabel.centerYAnchor),
        ])

        w.contentView = root
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private var intervalField: NSTextField?
    private var modePopup: NSPopUpButton?
    private var loopBox: NSButton?
    private var shuffleBox: NSButton?

    @objc private func addSelected() {
        guard let lt = leftTable else { return }
        let idxs = lt.selectedRowIndexes
        guard !idxs.isEmpty else { return }
        for i in idxs {
            guard i < library.count else { continue }
            items.append(library[i].path)
        }
        rightTable?.reloadData()
    }

    @objc private func removeSelected() {
        guard let rt = rightTable else { return }
        let idxs = rt.selectedRowIndexes
        guard !idxs.isEmpty else { return }
        for i in idxs.reversed() where i < items.count { items.remove(at: i) }
        rt.reloadData()
    }

    @objc private func moveUp() {
        guard let rt = rightTable, let row = rt.selectedRowIndexes.first, row > 0 else { return }
        items.swapAt(row, row - 1)
        rt.reloadData()
        rt.selectRowIndexes(IndexSet(integer: row - 1), byExtendingSelection: false)
    }

    @objc private func moveDown() {
        guard let rt = rightTable, let row = rt.selectedRowIndexes.first,
              row + 1 < items.count else { return }
        items.swapAt(row, row + 1)
        rt.reloadData()
        rt.selectRowIndexes(IndexSet(integer: row + 1), byExtendingSelection: false)
    }

    @objc private func cancelTapped() { window?.close() }

    @objc private func saveTapped() {
        var p = preset
        p.items = items
        p.intervalSeconds = max(3, Double(intervalField?.stringValue ?? "") ?? preset.intervalSeconds)
        p.advanceMode = (modePopup?.indexOfSelectedItem == 1) ? .onEnd : .timer
        p.loops = loopBox?.state == .on
        p.shuffles = shuffleBox?.state == .on
        onSave?(p)
        window?.close()
    }
}

extension PlaylistEditorWindow: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === leftTable ? library.count : items.count
    }

    func tableView(_ tableView: NSTableView,
                   viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let label: NSTextField
        if let reused = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField {
            label = reused
        } else {
            label = NSTextField(labelWithString: "")
            label.identifier = id
            label.font = NSFont.systemFont(ofSize: 12)
            label.lineBreakMode = .byTruncatingMiddle
        }
        if tableView === leftTable {
            label.stringValue = row < library.count ? library[row].displayName : ""
        } else {
            let path = row < items.count ? items[row] : ""
            label.stringValue = (path as NSString).lastPathComponent
        }
        return label
    }
}
