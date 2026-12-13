# Terminal compatibility

The default Smoosh window runs through its private tmux host. Use a direct window for applications that send Kitty graphics. Open a separate instance from the package root.

```sh
open -n .build/Smoosh.app --args --direct
```

The direct window starts its own shell. Closing it ends the shell and its PTY. The default Smoosh window can stay attached to its hosted session.

## Regression test

On an Apple Silicon Mac with a logged-in desktop, put `nvim`, `tmux` and Python 3 on `PATH`, then run:

```sh
python3 scripts/test-terminal-compatibility.py
```

The test opens real Smoosh windows and delivers AppKit key and mouse events to those windows. Its SSH server uses a single connection on an ephemeral IPv4 loopback port, disposable host and client keys, and a forced fixture command. It requires the macOS OpenSSH tools and does not require enabling Remote Login. The fixture uses a private home, host socket, and configuration directory.

The same editor fixture runs locally and through `ssh -tt` in the hosted terminal. It verifies that a mouse click selects the intended Neovim cell, Right Arrow moves one cell and a key edits it, and quitting restores the original primary screen with native drag selection. During a separate burst of numbered output, each of four window resizes produces a new PTY size that matches the renderer's rows and columns. The foreground program acknowledges a different key and redraws with the current dimensions at each size.

## Rendering reference

Both window modes draw the first two uninterrupted four-cell swatches at the top left. The direct window also draws the two-color image below, starting on terminal row 4. The line `smoosh render reference` appears on row 8 in both modes.

| Fixture | Expected left half | Expected right half | Hosted tmux 3.8 | Direct Ghostty |
| --- | --- | --- | --- | --- |
| SGR `48;2` background swatches | Blue `#2573A9` | Orange `#D9612B` | Both swatches | Both swatches |
| Kitty `a=T,f=24` raw RGB image, 4 × 2 pixels with an 8 × 3 cell placement | Cyan `#00F1A1` | Magenta `#DF2AA7` | Window background in the placement | Both image halves |

The AppKit regression samples Ghostty's rendered pixel buffer. The fixture covers 24-bit backgrounds and one raw RGB Kitty upload and placement. Other image protocols and Kitty transport modes are outside this fixture. [Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/)
