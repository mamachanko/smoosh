# Smoosh Handcrafted

![Smoosh reference workspace with a graphite clay frame, orange main tab, Neovim, Codex, and a shell](previews/workspace@1x.png)

[Approved B artwork](previews/approved-b.png) · [Standard preview](previews/workspace@1x.png) · [Retina preview](previews/workspace@2x.png) · [Controls and materials](previews/controls-and-materials.png) · [Mochi expressions](previews/mochi-expressions.png)

The reference workspace fills a 1280 × 800 pt canvas. The projects sidebar takes about a sixth of the width, Neovim fills the large central pane, and Codex sits above a shell on the right. The sample Swift, agent messages and Git output are fixture text typeset by Core Text. The canvas includes a narrow putty surround for the window shadow.

## Use the assets

| Asset | Integration |
| --- | --- |
| [`Assets.xcassets`](Assets.xcassets) | Add `AppIcon.appiconset` to the macOS target’s asset catalog and select `AppIcon`. The set covers 16, 32, 128, 256 and 512 pt at 1× and 2× and includes a 1024 px master. |
| [`artwork/wordmark.png`](artwork/wordmark.png) | Place the transparent lowercase clay wordmark beside the traffic lights. Keep its proportions. The reference puts it in a 91 × 27 pt box. |
| [`artwork/control-*.png`](artwork) | Transparent add, split and settings symbols. Place them over native hit regions with accessible names and independent focus outlines. |
| [`artwork/folder-*.png`](artwork) | Transparent persimmon, pistachio and lavender folders. The reference uses a 29 × 25 pt box. Keep project names visible in the expanded sidebar and available to VoiceOver in icons-only mode. |
| [`artwork/graphite.png`](artwork/graphite.png) | Tile the seamless 640 × 648 px source at 320 × 324 pt. Clip it to the frame, sidebar and seams so it can also stretch with the clay furniture. |
| [`artwork/persimmon.png`](artwork/persimmon.png), [`artwork/vanilla.png`](artwork/vanilla.png) | Small tileable material samples for active tabs and cream clay. Keep the samples and their shading outside the terminal backing surface. |
| [`artwork/mochi-*.png`](artwork) | Six transparent 320 × 204 px poses share a bottom alignment. At rest use the peek pose. `mochi-peek-reference.png` is the lower-resolution cutout of the approved scene used in the workspace preview. |
| [`palette.json`](palette.json) | sRGB tokens for the graphite furniture, screen, text, syntax, accent and status colours. `ink` uses the screen colour for labels on bright persimmon. |

## Surfaces and type

Light the clay from the upper left. Use a soft vanilla lift at the upper rim and a short, dark lower-right contact shadow on raised pieces. Recess sides and inactive tabs with a darker lower edge. Keep grain matte and shallow, with softly irregular silhouettes. The reference uses an 11 pt gap for the two terminal seams and a 10 pt outer edge. Preserve those clear boundaries when adding or resizing panes.

Use a flat `#211F1D` fill for each screen. End every fingerprint, highlight and shadow at its well. Paint the cursor, syntax, diff text and status line as flat cell content. Keep terminal and selection layers independent of any resizing or motion on the frame. The sample grid uses JetBrains Mono Regular at 16 pt, 9.6 pt cell advance and 24 pt baselines, with ligatures off. UI labels use the macOS rounded system font at 14–16 pt. The wordmark is raster artwork.

## Controls and status

![Samples of tabs, agent states and clay materials](previews/controls-and-materials.png)

| State | Visible cue |
| --- | --- |
| Rest | Graphite, with the label inset into a dark recess. |
| Hover | Raise the graphite face slightly and lighten its edge. |
| Pressed | Compress the face by 3 pt and drop its contact shadow. Keep the hit region fixed. |
| Focused | Use a 2 pt butter outline with 3 pt of separation. Draw the outline over whichever persistent state has keyboard focus. |
| Selected | Persimmon face and charcoal label. Expose selection programmatically and preserve the raised shape when colour is unavailable. |
| Disabled | Recess the face and mute the label. Report the disabled state through the native control. |

| Agent state | Shape | Colour |
| --- | --- | --- |
| Working | Pulse line | Persimmon |
| Needs input | Exclamation | Butter |
| Ready | Check | Pistachio |
| Failed | Cross | Watermelon |
| Idle | Solid circle | Muted vanilla |
| Unknown | Hollow circle | Muted vanilla |

Use the text label with every shape. Use vanilla labels on graphite and retain the same static symbols with Reduce Motion. The active label on the orange tab is charcoal for contrast. The example uses native-size typography even when rendered at Retina scale.

## Mochi

![A tiny cream clay figure peeking, nodding, glancing, dozing, pointing, and sitting next to a miniature version](previews/mochi-expressions.png)

Mochi hugs the bottom of the sidebar. Use the resting pose to peek, nod on confirmed success, glance on failure, doze when idle, point on reported input requests, and show the miniature as an occasional discovery. Keep the body at folder-row scale. Draw each pose on its own decorative layer, with room for its silhouette outside the grids and control targets.

## Render and verify

Run the renderer from the repository root on macOS with Command Line Tools installed.

```sh
swift "$PWD/design/handcrafted/tools/render.swift"
```

The renderer writes the workspace, control sheet and expression sheet under `previews/`. View the two workspace PNGs at the same **1280 × 800 pt** reading size, using 1280 × 800 physical pixels on a standard display and 2560 × 1600 on a Retina display. Both PNGs are drawn from the same point layout. The 2× render has smoother glyph edges and retains the line breaks, alignment and cursor position of the standard preview. Blank regions from all three panes and a gap between editor rows sampled exactly `#211F1D` at both scales.

| Checked pair | WCAG contrast ratio |
| --- | --- |
| Vanilla text on flat screen | 13.61:1 |
| Muted line numbers on flat screen | 6.86:1 |
| Syntax and agent colours on flat screen | 5.90–10.68:1 |
| Charcoal text on sampled orange tab surfaces | At least 4.73:1 |
| Vanilla control labels on sampled graphite | At least 7.73:1 |
| Agent symbols on sampled graphite | At least 3.35:1 |

Contrast uses sRGB relative luminance. For textured surfaces, the values use the lowest contrast in the sampled areas adjacent to the controls. Both previews and the icon catalog were verified on Apple Silicon. All ten icon images passed a macOS `iconutil` pack and unpack. The workspace files are design exports. Test a live app on physical standard and Retina displays when the terminal renderer is integrated. [WCAG 2.2 contrast criteria](https://www.w3.org/TR/WCAG22/#contrast-minimum)

[Sources, prompts and reuse terms](PROVENANCE.md)
