# Design

Open `index.html` in a browser for a gallery of every screen.

| Path | What it is |
|---|---|
| `index.html` | Gallery of all 32 screens, grouped by flow |
| `screens/NN-<Id>.png` | Each screen rendered at 2x. The number is the reading order. |
| `html/<Id>.html` | Each screen as standalone HTML. Open in a browser and inspect to read exact sizes, colors and structure. |
| `screens.json` | Index: id, section, title, size, and the PNG, HTML and canvas file for each screen |
| `tokens.json` | Colors, type styles, spacing, radii, form factor sizes |
| `kit/ios.css` | The stylesheet the HTML uses. Each class stands for a native iOS component; the mapping is in `docs/09-design-system.md`. |
| `kit/colors_and_type.css`, `kit/fonts/` | Coder brand tokens and fonts. Lay Grotesk and FT System Mono are licensed fonts: see `docs/12-gaps-and-open-questions.md` before embedding them in an app. |
| `assets/logos/` | Coder wordmark, white and black |
| `canvas-source/` | The design canvas files (`*.dc.html`, `canvas.json`). The source that the PNG and HTML are generated from. Edit these in the design canvas, not by hand. |

## How to read a screen

1. Look at the PNG for the intended result.
2. Read the screen's section in `docs/10-screens.md` for what each element is,
   where its data comes from and what each interaction does.
3. Open the HTML only when a measurement or color is unclear.

The HTML is a drawing. Do not port its CSS. Build each element with the native
component named in `docs/09-design-system.md`, and let the system decide
metrics the system owns (bar heights, list insets, corner radii, materials).

## What is real and what is sample

- Structure, section names, statuses, action labels and settings names come
  from the web product.
- Names, numbers, repository contents, the user "Jordan Lee", the deployment
  `coder.example.com` and the version string are sample data.
- Items that are proposals rather than existing product behaviour are listed
  in `docs/12-gaps-and-open-questions.md`.

## Regenerating

```bash
node ../tools/render.mjs canvas-source .
```

Needs Node with Playwright and Chromium available. The script rewrites
`html/`, `screens/` and `screens.json`.

## Form factors

| Row | Size (pt) |
|---|---|
| iPhone | 390 x 844 |
| iPhone Duo, closed | 474 x 696 (assumed) |
| iPhone Duo, opened | 904 x 640 (assumed) |

The top of each phone screen leaves the status bar area empty on purpose. No
system status bar, keyboard or home indicator is drawn.
