import AppKit
import GhosttyTerminal

extension TerminalWindow: TerminalSurfaceSearchDelegate, TerminalSurfaceLifecycleDelegate, TerminalSurfaceOpenURLHandlingDelegate {
    func terminalDidStartSearch(needle: String?) {
        pane.showFind(needle: needle)
    }

    func terminalDidEndSearch() {
        pane.hideFind()
    }

    func terminalDidUpdateSearchTotal(_ total: Int?) {
        guard !pane.findBar.isHidden, !pane.findBar.queryField.stringValue.isEmpty else { return }
        pane.findBar.updateTotal(total)
    }

    func terminalDidUpdateSearchSelected(_ selected: Int?) {
        guard !pane.findBar.isHidden, !pane.findBar.queryField.stringValue.isEmpty else { return }
        pane.findBar.updateSelected(selected)
    }

    func terminalDidAttachSurface(_ surface: TerminalSurface) {
        terminal.attachedSurface = surface
    }

    func terminalDidDetachSurface() {
        terminal.attachedSurface = nil
        pane.hideFind()
    }

    func terminalShouldHandleOpenURL(_ value: String, kind: TerminalOpenURLKind) -> Bool {
        switch kind {
        case .html, .text:
            return false
        case .unknown, .osc8:
            guard let url = URL(string: value, encodingInvalidCharacters: false),
                  let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
                  let host = url.host, !host.isEmpty else { return true }
            // Ghostty can call from mouse handling while it holds its renderer lock.
            DispatchQueue.main.async { [openWebLink] in openWebLink(url) }
            return true
        }
    }
}
