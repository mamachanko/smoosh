# International input and display checks

Run the automated check from a logged-in macOS desktop session.

```sh
SMOOSH_TEST_SCENARIO=unicode swift test -c release --arch arm64
```

The check scripts the callbacks a macOS input method sends to the real Ghostty AppKit view. A disposable in-memory terminal backend captures input bytes, reports cursor positions and renders a mixed-width line. The check compares selection bytes directly with the original UTF-8 bytes and exercises simulated backing-scale changes. It leaves the keyboard input source and system clipboard alone.

## System IME and displays

Use a fresh Smoosh window running Zsh in a UTF-8 locale. Use Japanese Kana–Romaji input and, for the display pass, connect a standard 1× and a Retina 2× display.

1. Run `IFS= read -r probe; printf '%s' "$probe" | hexdump -C`. Type `nihon` and press Space to open conversion candidates. Confirm the panel appears at the terminal cursor, then press Escape to cancel the composition. Press Escape again if the first press returns to preedit. Submit the empty line with Return and check that no bytes were captured.
2. Run the same command again. Convert `nihon` to `日本`. Press Return to commit, then Return again to submit the line. Confirm the command prints exactly `e6 97 a5 e6 9c ac`.
3. Paste this line into Zsh and narrow the window until the output wraps. It includes a decomposed `e` with U+0301, CJK glyphs and an emoji.

   ```sh
   mixed='A漢é🙂界ZA漢é🙂界ZA漢é🙂界ZA漢é🙂界ZA漢é🙂界ZA漢é🙂界ZA漢é🙂界Z'
   printf '%s\n' "$mixed"
   ```

4. Drag from the first `A` to the last `Z` across the soft wrap. Copy with **⌘C** and enter `printf '%s' "$mixed" | cmp - <(pbpaste)`. Success prints nothing. Repeat after widening the window enough to fit the line.
5. Paste the value of `mixed` at the prompt. Use Left and Right around `漢é🙂` and edit the adjacent ASCII letters. Check where the cursor lands and that the neighboring glyphs stay intact. Clear the prompt with **Ctrl+C**.
6. Move the live window from 2× to 1× and back with a candidate panel open. Check that the panel follows the cursor or reopens at the same cell if macOS closes it during the move. Check that glyphs and the cursor stay sharp at both scales, the cursor spans the expected cell, and selecting across a wide glyph produces the same highlight and clipboard bytes. Repeat while resizing on each display.
7. Record the macOS version, IME, displays and backing scales alongside any discrepancies.
