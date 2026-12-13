# Smoosh

Smoosh opens a native AppKit terminal window on Apple Silicon. Its first shell starts in your home directory. With tmux installed, closing the window or quitting leaves the shell running. Open Smoosh again to reconnect. Type `exit` in the shell to end the session.

## Build and run

Use an Apple Silicon Mac running macOS 14 or later and Xcode or Command Line Tools with Swift 6.2 or later. The first build downloads the pinned SwiftPM dependencies and GhosttyKit XCFramework. Install tmux 3.8 or later for session persistence. Smoosh looks on `PATH` and in the standard Homebrew executable directories. If the host is unavailable, the window opens a regular shell and indicates that session persistence is unavailable.

Open `Package.swift` in Xcode and run the **Smoosh** scheme on **My Mac**. To build an ad-hoc-signed app bundle from the same package, use:

```sh
./scripts/build-app
open .build/Smoosh.app
```

## Terminal settings

Press **⌘,** and choose a font family, size, ligatures and terminal colors. Select **Apply** to update the running terminal and save the changes to `~/Library/Application Support/Smoosh/config.toml`. **Reveal TOML in Finder** opens the containing folder.

You can also edit the file directly. Save it as UTF-8. Missing settings use the defaults, and the settings window reports syntax or value errors while the app keeps the last working appearance. Fix the file and save it again to recover. Applying through the app updates the changed settings and preserves other values, comments and formatting. For panel editing, put the settings on individual lines in `[terminal]`, `[terminal.colors]` or `[scratch]`. The panel reports settings it cannot edit safely, such as a font family in a multiline string. Set `SMOOSH_CONFIG_FILE` when launching Smoosh from the command line to use a separate config file.

## Scratch terminal

Choose **Window → Toggle Scratch Terminal** to open a drop-down shell with its own working directory and session. Toggle it again or close the panel to return keyboard input to the previous window. Hiding the panel leaves its shell and running jobs intact. With tmux installed, the scratch session can also reconnect after Smoosh quits.

The global shortcut is off by default. In **Settings → Scratch Terminal**, enable it and choose **Apply**, or edit these values in TOML:

```toml
[scratch]
enabled = true
shortcut = "control+option+shift+space"
```

Use at least two of `command`, `control`, `option` and `shift`, followed by a letter, digit, `space`, `grave` or `f1` through `f20`. Letters and digits refer to positions on a US keyboard. If the combination is unavailable, choose another in Settings. Smoosh stays running after its last window closes while the global shortcut is active. Use **⌘Q** to quit.

When you apply a shortcut, Smoosh checks macOS system shortcuts and briefly asks for exclusive access to detect another app's exclusive binding. That check can briefly interrupt a shared binding. Smoosh then registers a shared binding, so apps with the same shared shortcut can respond together. If another app later registers the shortcut exclusively, choose a different combination in Smoosh.

## Smoke test

Run these checks from a logged-in desktop session with `nvim` and `tmux` on `PATH`.

```sh
swift test -c release --arch arm64
SMOOSH_TEST_HOSTED=1 swift test -c release --arch arm64
./scripts/build-app
./scripts/test-reattach
./scripts/measure-launch
```

The two SwiftPM invocations each open real AppKit terminal windows and deliver local `NSEvent` keystrokes. The direct shell test covers a disposable PTY, selection, resize, Neovim, Command-Q routing and input during 50,000 lines of output. The direct test also opens Settings with **⌘,**, verifies both edit directions against the same shell and checks recovery from invalid TOML in a disposable profile. The hosted test delivers a fresh key to a surviving counter, finds the restored unsaved Neovim buffer in Ghostty's terminal surface, and confirms that resizing the window updates the same Neovim process with its cursor and buffer intact. It also checks that a live font change adjusts the grid while preserving the same Neovim state. The interaction tests exercise protected paste and live scrollback search. They also verify exact wrapped-line copy and Command-clicking an explicit terminal link in both direct and hosted shells. [Smoke tests](Tests/SmooshTests/TerminalSmokeTests.swift) · [Interaction tests](Tests/SmooshTests/TerminalInteractionTests.swift)

`test-reattach` launches the actual app bundle with a private test socket, disposable shell configuration and a Finder-style `PATH`. It checks that both `SIGKILL` and a normal AppKit quit preserve a live counter and shell. It also checks Neovim's state after a crash, nested tmux on another private socket, exact session recovery after host loss, direct shell fallback and app closure on shell exit while a separate session survives. [Crash test source](scripts/test-reattach)

To verify clipboard behavior in the packaged app, run `printf 'smoosh-selection\n'`, drag across the printed text and press **⌘C**. Paste it at the prompt with **⌘V** and confirm the text matches. Clear the prompt with **Ctrl+C**. For resize and Neovim, run `stty size` before and after dragging the window edge, then run `nvim -u NONE -i NONE`, enter `:q`, and confirm the shell accepts another command.

See the [international input and display checks](docs/international-input.md) for the automated Unicode scenario and the manual IME and Retina checklist.

[Terminal compatibility](docs/terminal-compatibility.md) covers the Neovim, tmux, SSH and rendering regression and shows how to open a direct shell for Kitty graphics.

## Ghostty embedding

SwiftPM pins `libghostty-spm` to `2.2.2026120701` (`54ceb7386c124b215b90793d21d7157bfac7e797`), which uses Ghostty `e92100b9874c33aa8a1d6b27304a19758ca42e04` plus the distributor's patch stack. SwiftPM verifies the XCFramework archive against SHA-256 `a80aeef0fe520f19d394a0cb692ec02070e7a63987d6fc3305d7bb1ca6dc97aa`. The binary archive includes its source pin, patch and notices. [SwiftPM package](https://github.com/Lakr233/libghostty-spm/tree/2.2.2026120701), [Ghostty source](https://github.com/ghostty-org/ghostty/tree/e92100b9874c33aa8a1d6b27304a19758ca42e04)

`TerminalWindow` mounts the dependency's AppKit view. Ghostty supplies the terminal grid, input handling and Metal rendering, including its IOSurface-backed macOS layer. The Smoosh bundle includes the dependency's terminfo resources and disables Ghostty shell integration. This build of Ghostty omits custom shaders, its debug inspector, and Sentry. [Build configuration and patches](https://github.com/Lakr233/libghostty-spm/tree/2.2.2026120701#trimmed-build)

### Session host and renderer

Ghostty's `.exec` backend owns its PTY and cannot adopt an existing PTY. Smoosh keeps the full Ghostty AppKit and Metal surface by running a disposable tmux client in that PTY. A private tmux server owns the shell's PTY, screen and bounded in-memory history. Each attach renders the server's current screen and forwards input and window-size changes. Smoosh starts tmux with an explicit private socket and config, clears tmux routing variables before launching the shell and leaves the normal tmux keyboard prefix available to programs inside the shell.

The host keeps a UUID for the default session under a user-private temporary directory. Reconnects require an exact session match. If the server or session has ended, Smoosh starts a fresh shell with a fresh identity and labels the window. Only identity and synchronization files are written by this implementation. The user's shell keeps its own history policy. Once a second, the hosted window checks whether its session still exists so it can close after the shell ends.

This path adds a tmux runtime dependency, a second PTY and another terminal parser. Ghostty builds its scrollback from the current attachment. The host can redraw the live screen with output produced while detached, and holds up to 10,000 lines per pane in RAM. Older detached lines are unavailable in Ghostty's native scrollback. Terminal capabilities depend on the tmux host. Both modes render 24-bit colors. Kitty graphics render in direct mode.

The pinned package also includes `InMemoryTerminalSession`, which connects Ghostty's full Metal surface to a host-managed PTY and can feed replay history without issuing terminal replies. That path would require a separate host process, a protocol for restoring terminal state at a consistent point and an ordered handoff to live bytes. A standalone VT library would still need those pieces and would add a separate macOS renderer and input integration. The crash probe establishes independent PTY ownership with the full Metal surface, so this milestone keeps the existing renderer. [Host-managed interface](https://github.com/Lakr233/libghostty-spm/blob/2.2.2026120701/Sources/GhosttyTerminal/InMemory/InMemoryTerminalSession.swift)

## Initial measurements

Apple M5 MacBook Air with 24 GB RAM, macOS 27.2.1 (26B131), Swift 6.4.2 Command Line Tools and Neovim 0.12.7. Release build, 900 × 560 point window, default 14 pt font and initial PTY grid of 105 columns × 30 rows. The display refresh rate was unrecorded. The Xcode GUI and physical pointer/clipboard walkthrough remain unverified on this machine.

| Sample | Result |
| --- | --- |
| Fresh bundled process to disposable Zsh startup marker on a real PTY, five sequential runs | 205.3, 173.1, 162.7, 165.6 and 155.8 ms, median 165.6 ms |
| AppKit key event to shell acknowledgement of a single character, five warm samples | 2.35–2.39 ms |

The launch probe includes minimal login-shell startup and OS cache state was uncontrolled. The key samples include a shell read, a file write and 2 ms polling for acknowledgement. They establish an initial end-to-end baseline for this build. Throughput, display cadence and direct renderer or PTY latency still need separate measurements.
