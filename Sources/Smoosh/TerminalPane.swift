import AppKit
import GhosttyTerminal

@MainActor
final class TerminalPane: NSView, NSMenuItemValidation {
    let terminal: TerminalInteractionView
    let findBar = TerminalFindBar()

    init(terminal: TerminalInteractionView) {
        self.terminal = terminal
        super.init(frame: .zero)
        addSubview(terminal)
        addSubview(findBar)
        findBar.isHidden = true
        findBar.onSearch = { [weak self] query in
            self?.terminal.performBindingAction("search:\(query)")
        }
        findBar.onNavigate = { [weak self] forward in
            self?.navigate(forward: forward)
        }
        findBar.onClose = { [weak self] in
            self?.closeFind(nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Terminal panes are created in code")
    }

    override func layout() {
        super.layout()
        let barHeight = findBar.isHidden ? 0 : TerminalFindBar.height
        terminal.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - barHeight))
        findBar.frame = NSRect(x: 0, y: terminal.frame.maxY, width: bounds.width, height: barHeight)
    }

    func showFind(needle: String? = nil) {
        let wasHidden = findBar.isHidden
        findBar.isHidden = false
        needsLayout = true
        layoutSubtreeIfNeeded()
        if let needle {
            findBar.queryField.stringValue = needle
        }
        if wasHidden || needle != nil {
            findBar.updateQuery()
        }
        findBar.queryField.selectText(nil)
    }

    func hideFind() {
        guard !findBar.isHidden else { return }
        let responder = window?.firstResponder
        let wasEditing = findBar.queryField.currentEditor().map { $0 === responder } ?? false
        let wasUsingControls = (responder as? NSView)?.isDescendant(of: findBar) == true
        findBar.isHidden = true
        findBar.resetSearch()
        needsLayout = true
        layoutSubtreeIfNeeded()
        if wasEditing || wasUsingControls {
            terminal.acquireProgrammaticFocus()
        }
    }

    @objc func findInScrollback(_ sender: Any?) {
        showFind()
    }

    @objc func findNextMatch(_ sender: Any?) {
        navigate(forward: true)
    }

    @objc func findPreviousMatch(_ sender: Any?) {
        navigate(forward: false)
    }

    @objc func closeFind(_ sender: Any?) {
        terminal.performBindingAction("end_search")
        hideFind()
    }

    @objc func clearScrollback(_ sender: Any?) {
        closeFind(nil)
        terminal.performBindingAction("clear_screen")
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(findNextMatch(_:)), #selector(findPreviousMatch(_:)):
            return !findBar.isHidden && findBar.canNavigate
        case #selector(closeFind(_:)):
            return !findBar.isHidden
        case #selector(findInScrollback(_:)), #selector(clearScrollback(_:)):
            return terminal.attachedSurface != nil
        default:
            return true
        }
    }

    private func navigate(forward: Bool) {
        guard !findBar.isHidden, findBar.canNavigate else { return }
        terminal.performBindingAction(forward ? "navigate_search:next" : "navigate_search:previous")
    }

    static func addEditMenuItems(to edit: NSMenu) {
        edit.addItem(.separator())
        let find = NSMenu(title: "Find")
        find.addItem(withTitle: "Find in Scrollback…", action: #selector(findInScrollback(_:)), keyEquivalent: "f")
        find.addItem(withTitle: "Find Next", action: #selector(findNextMatch(_:)), keyEquivalent: "g")
        find.addItem(withTitle: "Find Previous", action: #selector(findPreviousMatch(_:)), keyEquivalent: "G")
        find.addItem(withTitle: "Close Find", action: #selector(closeFind(_:)), keyEquivalent: "")
        let findItem = NSMenuItem()
        findItem.submenu = find
        edit.addItem(findItem)

        edit.addItem(withTitle: "Clear Scrollback", action: #selector(clearScrollback(_:)), keyEquivalent: "K")
    }
}
