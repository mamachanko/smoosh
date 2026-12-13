# Smoosh

Smoosh opens a native AppKit terminal window on Apple Silicon. It starts the user's login shell in their home directory. Close the window or quit Smoosh to end that terminal session.

## Build and run

Use an Apple Silicon Mac running macOS 14 or later and Xcode or Command Line Tools with Swift 6.2 or later. The first build downloads the pinned SwiftPM dependencies and GhosttyKit XCFramework.

Open `Package.swift` in Xcode and run the **Smoosh** scheme on **My Mac**. To build an ad-hoc-signed app bundle from the same package, use:

```sh
./scripts/build-app
open .build/Smoosh.app
```

## Terminal settings

Press **⌘,** and choose a font family, size, ligatures and terminal colors. Select **Apply** to update the running terminal and save the changes to `~/Library/Application Support/Smoosh/config.toml`. **Reveal TOML in Finder** opens the containing folder.

You can also edit the file directly. Save it as UTF-8. Missing settings use the defaults, and the settings window reports syntax or value errors while the app keeps the last working appearance. Fix the file and save it again to recover. Applying through the app preserves additional TOML keys and tables, reformats the file and removes comments. Set `SMOOSH_CONFIG_FILE` when launching Smoosh from the command line to use a separate config file.

## Smoke test

Run this from a logged-in desktop session with `nvim` on `PATH`:

```sh
swift test -c release --arch arm64
./scripts/measure-launch
```

The SwiftPM test opens the same AppKit terminal window with a disposable Zsh profile. It sends `NSEvent` keystrokes to the window and a drag gesture to the terminal view. It checks the real PTY, changes window size and polls the shell for its new dimensions, quits a real Neovim instance, then verifies that input typed during 50,000 lines of output reaches the shell. The smoke checks that the renderer exposes a selected region without using the system clipboard. It also opens Settings with **⌘,**, verifies both edit directions against the same shell and checks recovery from invalid TOML in a disposable profile. [Test source](Tests/SmooshTests/TerminalSmokeTests.swift)

To verify clipboard behavior in the packaged app, run `printf 'smoosh-selection\n'`, drag across the printed text and press **⌘C**. Paste it at the prompt with **⌘V** and confirm the text matches. Clear the prompt with **Ctrl+C**. For resize and Neovim, run `stty size` before and after dragging the window edge, then run `nvim -u NONE -i NONE`, enter `:q`, and confirm the shell accepts another command.

## Ghostty embedding

SwiftPM pins `libghostty-spm` to `2.2.2026120701` (`54ceb7386c124b215b90793d21d7157bfac7e797`), which uses Ghostty `e92100b9874c33aa8a1d6b27304a19758ca42e04` plus the distributor's patch stack. SwiftPM verifies the XCFramework archive against SHA-256 `a80aeef0fe520f19d394a0cb692ec02070e7a63987d6fc3305d7bb1ca6dc97aa`. The binary archive includes its source pin, patch and notices. [SwiftPM package](https://github.com/Lakr233/libghostty-spm/tree/2.2.2026120701), [Ghostty source](https://github.com/ghostty-org/ghostty/tree/e92100b9874c33aa8a1d6b27304a19758ca42e04)

`TerminalWindow` mounts the dependency's AppKit view. Ghostty supplies the terminal grid, input handling and Metal rendering, including its IOSurface-backed macOS layer. The Smoosh bundle includes the dependency's terminfo resources and disables Ghostty shell integration. This build of Ghostty omits custom shaders, its debug inspector, and Sentry. [Build configuration and patches](https://github.com/Lakr233/libghostty-spm/tree/2.2.2026120701#trimmed-build)

The `.exec` backend used by this window opens and owns the PTY and shell. It cannot attach to an existing PTY, and freeing the surface ends its child command. This binary also exposes the distributor's host-managed backend through `InMemoryTerminalSession`. A separate host can own the PTY and connect its bytes and terminal-size updates to the surface through that interface. Reattachment still needs session identity and a way to restore terminal state and connect live output without a gap. The distributor adds a history feed that suppresses protocol replies during replay. These behaviors need verification with a separate host in #4. [Host-managed interface](https://github.com/Lakr233/libghostty-spm/blob/2.2.2026120701/Sources/GhosttyTerminal/InMemory/InMemoryTerminalSession.swift)

## Initial measurements

Apple M5 MacBook Air with 24 GB RAM, macOS 27.2.1 (26B131), Swift 6.4.2 Command Line Tools and Neovim 0.12.7. Release build, 900 × 560 point window, default 14 pt font and initial PTY grid of 105 columns × 30 rows. The display refresh rate was unrecorded. The Xcode GUI and physical pointer/clipboard walkthrough remain unverified on this machine.

| Sample | Result |
| --- | --- |
| Fresh bundled process to disposable Zsh startup marker on a real PTY, five sequential runs | 205.3, 173.1, 162.7, 165.6 and 155.8 ms, median 165.6 ms |
| AppKit key event to shell acknowledgement of a single character, five warm samples | 2.35–2.39 ms |

The launch probe includes minimal login-shell startup and OS cache state was uncontrolled. The key samples include a shell read, a file write and 2 ms polling for acknowledgement. They establish an initial end-to-end baseline for this build. Throughput, display cadence and direct renderer or PTY latency still need separate measurements.
