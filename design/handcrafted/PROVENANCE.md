# Sources and reuse

| Material | Source and terms |
| --- | --- |
| Handcrafted reference | [Approved B — Handcrafted](previews/approved-b.png), originally generated with the built-in OpenAI image generation tool for this project. The terminal text and layout illustrate the [project specification](https://github.com/mamachanko/smoosh/issues/1). |
| Wordmark, folder and control sprites, materials and reference Mochi | Cropped or sampled from approved B for this kit. Sprites were isolated over alpha and texture samples were processed into tiles. |
| Icon and six expression sprites | Made with the built-in OpenAI image generation tool using B as the visual reference and the prompts below. The artwork was cleaned for alpha, cropped and exported at its delivery sizes. |
| JetBrains Mono Regular | Unmodified v2.304 `JetBrainsMono-Regular.ttf`. Retain the bundled SIL Open Font License 1.1 and copyright notice with redistributed copies. The font cannot be sold by itself, and the license governs modified font distribution. [Upstream release](https://github.com/JetBrains/JetBrainsMono/tree/v2.304) · [Bundled notice](fonts/OFL.txt) |
| Rounded UI labels | macOS supplies SF Pro Rounded through `NSFontDescriptor.SystemDesign.rounded`. Keep resolving it through the system APIs. Apple font files are reserved for system use and stay out of distributed packages. [Apple typography guidelines](https://developer.apple.com/design/human-interface-guidelines/typography) |

The project makes its kit artwork and renderer available under the [repository’s MIT license](../../LICENSE), to the extent it holds the rights. The generated images are AI-assisted. OpenAI assigns its rights in the outputs subject to the applicable terms and law. Output may be similar to other work. [OpenAI terms](https://openai.com/policies/terms-of-use/)

Public name and mark clearance for **Smoosh**, its wordmark and its app icon remains open before distribution. Codex, Neovim, SwiftUI and Git are referenced only to identify the example workflow. Third-party names and marks retain their existing rights. The kit includes a standard macOS asset catalog. Additional icon appearances and submission checks belong to the distribution build.

## Generation prompts

Both prompts used the approved B image as a visual reference and requested transparent output.

### App icon

> Use case: logo-brand. DESIGN STYLE REFERENCE: the attached Smoosh B Handcrafted workspace. Generate a single macOS app icon on ACTUAL transparent background, square canvas 1024 x 1024. The design is a compact graphite-colored matte clay slab, a shallow handmade rounded square with extremely subtle wobbly edges, with a dark charcoal recessed horizontal rectangular terminal face, a chunky angled persimmon clay terminal chevron > and a short vanilla cream clay underscore _, large and legible. No other marks or text. Frontal, straight-on and orthographic with top-left studio lighting. Center slab, about 80 percent of canvas width and height, 10 percent transparent safety area around each edge. Shallow shadows, subtle fingerprints, graphite clay physical texture as in reference. Make direct, iconic, warmly tactile, read at 16 px. No piano keys, no traffic lights, no lettering, no external/background shadow. The icon is a new artwork, NOT a screenshot and NOT a repaint of the given interface.

### Mochi expressions

> Use case: illustration-story. MODEL REFERENCE: bottom-left corner of the attached Smoosh B Handcrafted workspace. Create Mochi's 3×2 expression sheet as six individual, strictly separated cutout clay sculptures on an ACTUAL TRANSPARENT BACKGROUND, 1536 by 1024 footprint. Exactly six equally sized cells, centers at 1/6, 3/6 and 5/6 of image width with identical character scale and bottom alignment in each row. Clear wide transparent gutters, no text, labels, borders, extra objects, shadows outside silhouettes or colored background. Tiny asymmetrical low cream clay lump, wider than tall, roughly 1.6 width to 1 height, flattened lower edge, two glossy very dark bead eyes, no mouth, no nose, no ears, no limbs. Top-left soft light, subtle fingerprints and warm cream clay as in attached. Keep Mochi a plain squashed blob as closely matching the model as possible. Top row left to right: neutral peeking with uneven bead eyes; success with tiny downward nod (same eyes and body); failure with sideways eye glance. Bottom row left to right: idle/dozing with a pair of eyes closed into tiny dark crescents; needs-input cue with head tilted and same clay shape's upper-right side forming a subtle raised tip pointing upper right, no separate arms; rare discovery with a miniature Mochi next to the standard one. No cheeks, anime face, text or goo.
