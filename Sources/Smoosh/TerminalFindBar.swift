import AppKit

@MainActor
final class TerminalFindBar: NSView, NSTextFieldDelegate {
    static let height: CGFloat = 38

    let queryField = NSTextField()
    private let status = NSTextField(labelWithString: "")
    private let previous = NSButton()
    private let next = NSButton()
    private let close = NSButton()
    private var submittedNeedle: [UInt8]?
    private(set) var total: Int?
    private(set) var selected: Int?

    var onSearch: ((String) -> Void)?
    var onNavigate: ((Bool) -> Void)?
    var onClose: (() -> Void)?

    var canNavigate: Bool { (total ?? 0) > 0 }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(srgbRed: 0x36 / 255.0, green: 0x31 / 255.0, blue: 0x2D / 255.0, alpha: 1).cgColor

        queryField.placeholderString = "Find in scrollback"
        queryField.setAccessibilityLabel("Find in scrollback")
        queryField.delegate = self
        queryField.controlSize = .small
        queryField.font = .systemFont(ofSize: 12)
        queryField.usesSingleLineMode = true
        queryField.cell?.sendsActionOnEndEditing = false
        queryField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        queryField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        status.alignment = .right
        status.textColor = NSColor(srgbRed: 0xAF / 255.0, green: 0xA6 / 255.0, blue: 0x9D / 255.0, alpha: 1)
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)

        configure(previous, symbol: "chevron.up", label: "Previous Match", action: #selector(goPrevious))
        configure(next, symbol: "chevron.down", label: "Next Match", action: #selector(goNext))
        configure(close, symbol: "xmark", label: "Close Find", action: #selector(dismiss))

        let row = NSStackView(views: [queryField, status, previous, next, close])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        addSubview(row)
        let preferredFieldWidth = queryField.widthAnchor.constraint(equalToConstant: 250)
        preferredFieldWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            preferredFieldWidth,
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        updateStatus()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Find bars are created in code")
    }

    func controlTextDidChange(_ notification: Notification) {
        updateQuery()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)):
            onClose?()
            return true
        case #selector(NSResponder.insertNewline(_:)):
            onNavigate?(true)
            return true
        default:
            return false
        }
    }

    func updateQuery() {
        let query = queryField.stringValue
        // Ghostty ignores ASCII case and emits no new count for a case-only edit.
        let uppercaseASCII = UInt8(ascii: "A")...UInt8(ascii: "Z")
        let needle = query.utf8.map { uppercaseASCII.contains($0) ? $0 | 0x20 : $0 }
        guard needle != submittedNeedle else { return }
        submittedNeedle = needle
        total = nil
        selected = nil
        updateStatus()
        onSearch?(query)
    }

    func resetSearch() {
        submittedNeedle = nil
        total = nil
        selected = nil
        updateStatus()
    }

    func updateTotal(_ total: Int?) {
        self.total = total
        updateStatus()
    }

    func updateSelected(_ selected: Int?) {
        self.selected = selected
        updateStatus()
    }

    private func updateStatus() {
        previous.isEnabled = canNavigate
        next.isEnabled = canNavigate
        if queryField.stringValue.isEmpty {
            status.stringValue = ""
        } else if let total, total == 0 {
            status.stringValue = "No matches"
        } else if let total, let selected, selected < total {
            status.stringValue = "\(selected + 1) of \(total)"
        } else if let total {
            status.stringValue = total == 1 ? "1 match" : "\(total) matches"
        } else {
            status.stringValue = "Searching…"
        }
    }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.imagePosition = .imageOnly
        button.bezelStyle = .accessoryBar
        button.controlSize = .small
        button.setAccessibilityLabel(label)
        button.toolTip = label
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 23).isActive = true
    }

    @objc private func goPrevious() {
        onNavigate?(false)
    }

    @objc private func goNext() {
        onNavigate?(true)
    }

    @objc private func dismiss() {
        onClose?()
    }
}
