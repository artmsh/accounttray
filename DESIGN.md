---
version: alpha
name: Apple-design-analysis
description: A photography-first interface that turns marketing into a museum gallery. Edge-to-edge product tiles alternate light and dark canvases, framed by SF Pro Display headlines with negative letter-spacing and a single Action Blue (#0066cc) interactive color. UI chrome recedes so the product can speak — no decorative gradients, no shadows on chrome, only the one signature drop-shadow under product imagery resting on a surface.

colors:
  primary: "#0066cc"
  primary-focus: "#0071e3"
  primary-on-dark: "#2997ff"
  ink: "#1d1d1f"
  body: "#1d1d1f"
  body-on-dark: "#ffffff"
  body-muted: "#cccccc"
  ink-muted-80: "#333333"
  ink-muted-48: "#7a7a7a"
  divider-soft: "#f0f0f0"
  hairline: "#e0e0e0"
  canvas: "#ffffff"
  canvas-parchment: "#f5f5f7"
  surface-pearl: "#fafafc"
  surface-tile-1: "#272729"
  surface-tile-2: "#2a2a2c"
  surface-tile-3: "#252527"
  surface-black: "#000000"
  surface-chip-translucent: "#d2d2d7"
  on-primary: "#ffffff"
  on-dark: "#ffffff"

typography:
  hero-display:
    fontFamily: "SF Pro Display, system-ui, -apple-system, sans-serif"
    fontSize: 56px
    fontWeight: 600
    lineHeight: 1.07
    letterSpacing: -0.28px
  display-lg:
    fontFamily: "SF Pro Display, system-ui, -apple-system, sans-serif"
    fontSize: 40px
    fontWeight: 600
    lineHeight: 1.1
    letterSpacing: 0
  display-md:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 34px
    fontWeight: 600
    lineHeight: 1.47
    letterSpacing: -0.374px
  lead:
    fontFamily: "SF Pro Display, system-ui, -apple-system, sans-serif"
    fontSize: 28px
    fontWeight: 400
    lineHeight: 1.14
    letterSpacing: 0.196px
  lead-airy:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 24px
    fontWeight: 300
    lineHeight: 1.5
    letterSpacing: 0
  tagline:
    fontFamily: "SF Pro Display, system-ui, -apple-system, sans-serif"
    fontSize: 21px
    fontWeight: 600
    lineHeight: 1.19
    letterSpacing: 0.231px
  body-strong:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 17px
    fontWeight: 600
    lineHeight: 1.24
    letterSpacing: -0.374px
  body:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 17px
    fontWeight: 400
    lineHeight: 1.47
    letterSpacing: -0.374px
  dense-link:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 17px
    fontWeight: 400
    lineHeight: 2.41
    letterSpacing: 0
  caption:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 14px
    fontWeight: 400
    lineHeight: 1.43
    letterSpacing: -0.224px
  caption-strong:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 14px
    fontWeight: 600
    lineHeight: 1.29
    letterSpacing: -0.224px
  button-large:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 18px
    fontWeight: 300
    lineHeight: 1.0
    letterSpacing: 0
  button-utility:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 14px
    fontWeight: 400
    lineHeight: 1.29
    letterSpacing: -0.224px
  fine-print:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 1.0
    letterSpacing: -0.12px
  micro-legal:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 10px
    fontWeight: 400
    lineHeight: 1.3
    letterSpacing: -0.08px
  nav-link:
    fontFamily: "SF Pro Text, system-ui, -apple-system, sans-serif"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 1.0
    letterSpacing: -0.12px

rounded:
  none: 0px
  xs: 5px
  sm: 8px
  md: 11px
  lg: 18px
  pill: 9999px
  full: 9999px

spacing:
  xxs: 4px
  xs: 8px
  sm: 12px
  md: 17px
  lg: 24px
  xl: 32px
  xxl: 48px
  section: 80px

components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    typography: "{typography.body}"
    rounded: "{rounded.pill}"
    padding: 11px 22px
  button-primary-focus:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    rounded: "{rounded.pill}"
  button-primary-active:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    rounded: "{rounded.pill}"
  button-secondary-pill:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.primary}"
    typography: "{typography.body}"
    rounded: "{rounded.pill}"
    padding: 11px 22px
  button-dark-utility:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-dark}"
    typography: "{typography.button-utility}"
    rounded: "{rounded.sm}"
    padding: 8px 15px
  button-pearl-capsule:
    backgroundColor: "{colors.surface-pearl}"
    textColor: "{colors.ink-muted-80}"
    typography: "{typography.caption}"
    rounded: "{rounded.md}"
    padding: 8px 14px
  button-store-hero:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    typography: "{typography.button-large}"
    rounded: "{rounded.pill}"
    padding: 14px 28px
  button-icon-circular:
    backgroundColor: "{colors.surface-chip-translucent}"
    textColor: "{colors.ink}"
    rounded: "{rounded.full}"
    size: 44px
  text-link:
    backgroundColor: transparent
    textColor: "{colors.primary}"
    typography: "{typography.body}"
  text-link-on-dark:
    backgroundColor: transparent
    textColor: "{colors.primary-on-dark}"
    typography: "{typography.body}"
  global-nav:
    backgroundColor: "{colors.surface-black}"
    textColor: "{colors.on-dark}"
    typography: "{typography.nav-link}"
    height: 44px
  sub-nav-frosted:
    backgroundColor: "{colors.canvas-parchment}"
    textColor: "{colors.ink}"
    typography: "{typography.tagline}"
    height: 52px
  product-tile-light:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.display-lg}"
    rounded: "{rounded.none}"
    padding: 80px
  product-tile-parchment:
    backgroundColor: "{colors.canvas-parchment}"
    textColor: "{colors.ink}"
    typography: "{typography.display-lg}"
    rounded: "{rounded.none}"
    padding: 80px
  product-tile-dark:
    backgroundColor: "{colors.surface-tile-1}"
    textColor: "{colors.on-dark}"
    typography: "{typography.display-lg}"
    rounded: "{rounded.none}"
    padding: 80px
  product-tile-dark-2:
    backgroundColor: "{colors.surface-tile-2}"
    textColor: "{colors.on-dark}"
    rounded: "{rounded.none}"
  product-tile-dark-3:
    backgroundColor: "{colors.surface-tile-3}"
    textColor: "{colors.on-dark}"
    rounded: "{rounded.none}"
  store-utility-card:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.body-strong}"
    rounded: "{rounded.lg}"
    padding: 24px
  configurator-option-chip:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.caption}"
    rounded: "{rounded.pill}"
    padding: 12px 16px
  configurator-option-chip-selected:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    rounded: "{rounded.pill}"
  search-input:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    rounded: "{rounded.pill}"
    padding: 12px 20px
    height: 44px
  floating-sticky-bar:
    backgroundColor: "{colors.canvas-parchment}"
    textColor: "{colors.ink}"
    typography: "{typography.body}"
    height: 64px
    padding: 12px 32px
  environment-quote-card:
    backgroundColor: "{colors.surface-tile-1}"
    textColor: "{colors.on-dark}"
    typography: "{typography.display-lg}"
    rounded: "{rounded.none}"
    padding: 80px
  footer:
    backgroundColor: "{colors.canvas-parchment}"
    textColor: "{colors.ink-muted-80}"
    typography: "{typography.fine-print}"
    padding: 64px
---

## Overview

Apple's web presence is a masterclass in **reverent product photography framed by near-invisible UI**. Every page is a stack of edge-to-edge product "tiles" — alternating light and dark canvases, each centered on a hero headline, a one-line tagline, two tiny blue pill CTAs, and an impossibly crisp product render. Nothing competes with the product. Typography is confident but quiet; color is either pure white, an off-white parchment, or a near-black tile; interactive elements are a single, quiet blue.

Density is unusually low even by contemporary SaaS standards. Each tile occupies roughly one viewport, and there is no decorative chrome — no borders, no gradients, no decorative frames, no shadows on headlines. Elevation appears only when a product image rests on a surface (a single soft `rgba(0, 0, 0, 0.22) 3px 5px 30px` drop for visual weight). The result is a catalog that feels more like a museum gallery: the wall disappears and the artifact takes over.

Store and shop surfaces retain the same chassis but switch modes. The product configurator (iPhone 17 Pro, accessories grid) introduces a tight grid of white utility cards at `{rounded.lg}` (18px) radius with a thin border, paired with a persistent thin sub-nav strip. The environment page leans darker and more editorial. Across all five surfaces the typographic system, spacing rhythm, and the single blue accent are consistent — this is one design language expressed at different volumes.

**Key Characteristics:**
- Photography-first presentation; UI recedes so the product can speak.
- Alternating full-bleed tile sections: white/parchment ↔ near-black, with the color change itself acting as the section divider.
- Single blue accent (`{colors.primary}` — #0066cc) carries every interactive element. No second brand color exists.
- Two button grammars: tiny blue pill CTAs (`{rounded.pill}`) and compact utility rects (`{rounded.sm}`).
- SF Pro Display + SF Pro Text — negative letter-spacing at display sizes for the signature "Apple tight" headline feel.
- Whisper-soft elevation used only when a product image needs to breathe — exactly one drop-shadow in the entire system.
- Tight two-row nav: slim `{component.global-nav}` + product-specific `{component.sub-nav-frosted}` with persistent right-aligned primary CTA.
- Section rhythm across multiple pages: light hero → dark product tile → light utility tile → dark tile → parchment footer — a predictable pulse.

## Colors

> **Source pages analyzed:** homepage, environment, store, iPhone 17 Pro buy page, accessories index. The color system is identical across all five surfaces; only the surface-mode mix differs.

### Brand & Accent
- **Action Blue** (`{colors.primary}` — #0066cc): The single brand-level interactive color. All text links, all blue pill CTAs ("Learn more", "Buy"), and the focus ring root. This is Apple's quiet but universal "click me" signal. Press state shifts to a slightly darker variant via the active scale transform rather than a hex change.
- **Focus Blue** (`{colors.primary-focus}` — #0071e3): A marginally brighter sibling of Action Blue, reserved for the keyboard focus ring on buttons (`outline: 2px solid`).
- **Sky Link Blue** (`{colors.primary-on-dark}` — #2997ff): A brighter blue used on dark surfaces for in-copy links and inline callouts, where Action Blue would disappear against the tile background.

### Surface
- **Pure White** (`{colors.canvas}` — #ffffff): The dominant canvas. Content, utility cards, store tiles, configurator grids.
- **Parchment** (`{colors.canvas-parchment}` — #f5f5f7): The signature Apple off-white. Used for alternating light tiles, footer region, and the default page canvas in store utility sections. Just different enough from white to create rhythm.
- **Pearl Button** (`{colors.surface-pearl}` — #fafafc): A near-white used as the fill for secondary "ghost" buttons — lighter than the parchment canvas so the button still reads as a button against `{colors.canvas-parchment}`.
- **Near-Black Tile 1** (`{colors.surface-tile-1}` — #272729): The primary dark-tile surface on the homepage product grid.
- **Near-Black Tile 2** (`{colors.surface-tile-2}` — #2a2a2c): A micro-step lighter — used where a dark tile sits directly above or below Tile 1 to create the faintest separation.
- **Near-Black Tile 3** (`{colors.surface-tile-3}` — #252527): A micro-step darker — used at the bottom of the stack and in embedded video/player frames.
- **Pure Black** (`{colors.surface-black}` — #000000): Reserved for true void — video player backgrounds, edge-to-edge photographic overlays, the global nav bar background.
- **Translucent Chip Gray** (`{colors.surface-chip-translucent}` — #d2d2d7): The base hex of the translucent gray chip used over photography for circular control buttons. In production, applied at ~64% alpha as `rgba(210, 210, 215, 0.64)`.

### Text
- **Near-Black Ink** (`{colors.ink}` — #1d1d1f): The voice of every headline, every body paragraph, and the dark utility button's fill. Chosen instead of pure black to keep the page feeling photographic rather than printed.
- **Body** (`{colors.body}` — #1d1d1f): Same hex as ink — Apple uses one near-black tone for all text on light surfaces.
- **Body On Dark** (`{colors.body-on-dark}` — #ffffff): All text on dark tiles and on the global nav bar.
- **Body Muted** (`{colors.body-muted}` — #cccccc): Secondary copy on dark tiles where pure white would be too loud.
- **Ink Muted 80** (`{colors.ink-muted-80}` — #333333): Body text on the white Pearl Button surface — slightly softer than pure black.
- **Ink Muted 48** (`{colors.ink-muted-48}` — #7a7a7a): Disabled button text and legal fine-print.

### Hairlines & Borders
- **Divider Soft** (`{colors.divider-soft}` — #f0f0f0): The "border" tone on secondary buttons — functions as a ring shadow rather than a hard line. In production, often applied as `rgba(0, 0, 0, 0.04)`.
- **Hairline** (`{colors.hairline}` — #e0e0e0): The 1px hairline border on store utility cards and configurator chips.

### Brand Gradient
**No decorative gradients.** Atmospheric depth on product photography (the iPhone 17 Pro camera plate, the Apple Watch bands, AirPods reflections) is inherent to the imagery, not a CSS gradient overlay. The environment page's hero uses photographic atmosphere (mountain vista at dawn) but no gradient tokens are defined. Apple is the rare luxury-brand site with zero gradient-based design tokens.

## Typography

### Font Family
- **Display**: `SF Pro Display, system-ui, -apple-system, sans-serif` — Apple's proprietary display face, optimized for sizes ≥ 19px. Defines the voice of every headline.
- **Body / UI**: `SF Pro Text, system-ui, -apple-system, sans-serif` — the text-optimized variant used for body copy, captions, buttons, and links below 20px.
- **OpenType features**: `font-variant-numeric: numerator` is enabled on numeric links (pricing tables, spec sheets). Display sizes rely on tight tracking rather than contextual ligatures.

### Hierarchy

| Token | Size | Weight | Line Height | Letter Spacing | Use |
|---|---|---|---|---|---|
| `{typography.hero-display}` | 56px | 600 | 1.07 | -0.28px | Hero headline; the signature "Apple tight" tracking |
| `{typography.display-lg}` | 40px | 600 | 1.10 | 0 | Tile headlines atop every product tile |
| `{typography.display-md}` | 34px | 600 | 1.47 | -0.374px | Section heads (SF Pro Text at display proportions) |
| `{typography.lead}` | 28px | 400 | 1.14 | 0.196px | Product tile subcopy |
| `{typography.lead-airy}` | 24px | 300 | 1.5 | 0 | Environment-page lead paragraphs (the rare weight 300) |
| `{typography.tagline}` | 21px | 600 | 1.19 | 0.231px | Sub-tile tagline; sub-nav category name |
| `{typography.body-strong}` | 17px | 600 | 1.24 | -0.374px | Inline strong emphasis |
| `{typography.body}` | 17px | 400 | 1.47 | -0.374px | Default paragraph |
| `{typography.dense-link}` | 17px | 400 | 2.41 | 0 | Footer / store utility link lists (relaxed leading) |
| `{typography.caption}` | 14px | 400 | 1.43 | -0.224px | Secondary captions, button text |
| `{typography.caption-strong}` | 14px | 600 | 1.29 | -0.224px | Emphasized captions |
| `{typography.button-large}` | 18px | 300 | 1.0 | 0 | Store hero CTAs (the rare weight 300) |
| `{typography.button-utility}` | 14px | 400 | 1.29 | -0.224px | Utility/nav button labels |
| `{typography.fine-print}` | 12px | 400 | 1.0 | -0.12px | Fine-print, footer body |
| `{typography.micro-legal}` | 10px | 400 | 1.3 | -0.08px | Micro legal disclaimers |
| `{typography.nav-link}` | 12px | 400 | 1.0 | -0.12px | Global nav menu items |

### Principles

- **Negative letter-spacing at display sizes.** Every headline at 17px and up carries a slight tracking tighten (`-0.12 → -0.374px`). This produces the iconic "Apple tight" headline cadence. Never used at 12px or below.
- **Body copy at 17px, not 16px.** Apple breaks the SaaS convention and runs paragraph text at 17px. The extra pixel gives the page an unmistakable "reading, not scanning" pace.
- **Weight 300 is real and rare.** Used deliberately on a handful of large-size reads (`{typography.button-large}` at 18px/300 and `{typography.lead-airy}` at 24px/300). It's not an accident — it's a light-atmosphere cue reserved for moments where the content should feel airy.
- **Weight 600, not 700, for headlines.** Apple's headlines sit at weight 600. Weight 700 is used sparingly for `{typography.tagline}` (21px) when a touch more assertion is needed.
- **Line-height is context-specific.** Display sizes use 1.07–1.19 (tight). Body uses 1.47. Utility link stacks in the footer/store use an unusually relaxed 2.41 (`{typography.dense-link}`). The 2.41 is not a bug — it's how the footer's dense link columns breathe.
- **Weight 500 is deliberately absent.** The ladder is 300 / 400 / 600 / 700. Mid-weight readings always use 600.

### Note on Font Substitutes
SF Pro is Apple's proprietary system font. When building off-system:

- Use `system-ui, -apple-system, BlinkMacSystemFont` as the first stack entry — on macOS/iOS/Safari this resolves to the real SF Pro.
- For non-Apple platforms, **Inter** (Google Fonts, variable) is the closest open-source equivalent. Inter at weight 600 with `font-feature-settings: "ss03"` approximates SF Pro's rounded "a" character.
- Nudge `letter-spacing` down by `-0.01em` on display sizes to re-create the Apple tight feel; Inter's default tracking runs slightly wider than SF Pro.
- For body text, tighten line-height by `0.03` (from 1.47 → 1.44) when substituting Inter — Inter's taller x-height needs less leading.

## Layout

### Spacing System
- **Base unit:** 8px. Sub-base values (2, 4, 5, 6, 7) are used for tight typographic adjustments; structural layout snaps to 8/12/16/20/24.
- **Tokens:** `{spacing.xxs}` 4px · `{spacing.xs}` 8px · `{spacing.sm}` 12px · `{spacing.md}` 17px · `{spacing.lg}` 24px · `{spacing.xl}` 32px · `{spacing.xxl}` 48px · `{spacing.section}` 80px.
- **Section vertical padding:** `{spacing.section}` (80px) inside a product tile; tiles stack edge-to-edge with 0 gap (the color change provides the break).
- **Card padding:** `{spacing.lg}` (24px) inside utility grid cards.
- **Button padding:** 8–11px vertical, 15–22px horizontal.
- **Universal rhythm constants:** the 17px body line-height multiplier (~25px line) and 21px tagline size show up on every analyzed page.

### Grid & Container
- **Max content width:** ~980px on text-heavy sections (environment), ~1440px on product grids (store, accessories), full-bleed for product tiles (homepage).
- **Column patterns:** 3 to 5 column utility card grid on store/accessories; 2-column side-by-side tiles on homepage occasional sections; single-column centered stack on product tile heroes.
- **Gutters:** 20–24px between cards in a utility grid.

### Whitespace Philosophy
Apple's whitespace is the product's pedestal. Every tile begins with at least 64px of air above its headline and 48–64px below. Product renders are never crowded; the nearest content to a product image is at least 40px away. The footer is the only area that breaks this — there, Apple goes deliberately dense to make the full information architecture visible at a glance.

## Elevation & Depth

| Level | Treatment | Use |
|---|---|---|
| Flat | No shadow, no border | Full-bleed tiles, global nav, footer, body sections |
| Soft hairline | 1px `rgba(0, 0, 0, 0.08)` border | Utility cards, sub-nav frosted-glass separator |
| Backdrop blur | `backdrop-filter: blur(N)` on Parchment 80% | Sub-nav and the iPhone buy floating sticky bar |
| Product shadow | `rgba(0, 0, 0, 0.22) 3px 5px 30px 0` | Product renders resting on a surface (the only true "shadow" in the system) |

**Shadow philosophy.** Apple uses **exactly one** drop-shadow, and it is applied to photographic product imagery — never to cards, never to buttons, never to text. Elevation in the UI comes from (a) surface-color change (light tile ↔ dark tile) and (b) backdrop-blur on sticky bars. The single shadow is about giving the product weight, not about UI hierarchy.

### Decorative Depth
- **Atmospheric imagery** on the environment page (photographic vista) supplies mood; no CSS gradient involved.
- **Edge-to-edge tile alternation** creates rhythm without borders or shadows — the color change itself is the divider.
- **Backdrop-filter blur** on `{component.sub-nav-frosted}` and `{component.floating-sticky-bar}` creates a "floating over content" effect that's functional, not decorative.

## Shapes

### Border Radius Scale

| Token | Value | Use |
|---|---|---|
| `{rounded.none}` | 0px | Full-bleed product tiles (no corner rounding) |
| `{rounded.xs}` | 5px | Inline links when styled as subtle chips (rare) |
| `{rounded.sm}` | 8px | Dark utility buttons (Sign In, Bag), inline card imagery |
| `{rounded.md}` | 11px | White Pearl Button capsules |
| `{rounded.lg}` | 18px | Store utility cards, accessories grid cards |
| `{rounded.pill}` | 9999px | Primary blue pill CTAs, sub-nav buy button, configurator option chips, search input — the signature Apple pill |
| `{rounded.full}` | 9999px / 50% | Circular control chips floating over photography |

### Photography Geometry
- **Hero imagery**: full-bleed, 21:9 or taller on the homepage; 16:9 on environment and shop pages. Product renders are photographic-realistic, often shot on a tinted surface that becomes the tile background.
- **Product renders**: PNG/WebP with transparency; rest on a surface tile and pick up the system shadow.
- **Accessory grid**: square 1:1 crops at `{rounded.lg}` (18px) radius, light neutral backgrounds, product centered with 20–40px internal padding.
- **No rounded imagery in hero tiles** — images are full-bleed rectangular. Rounding (`{rounded.sm}`, `{rounded.lg}`) appears only on inline card imagery.
- Lazy-loading via responsive `srcset` and `sizes` across all breakpoints; CDN-optimized WebP.

## Components

### Top Navigation

**`global-nav`** — Persistent, ultra-thin black nav bar pinned to the top of every page. Background `{colors.surface-black}`, height 44px, text `{colors.on-dark}` in `{typography.nav-link}` (12px / 400 / -0.12px tracking). Links are quiet, spaced ~20px apart, running edge-to-edge across the top. Right-aligned cluster: Search, Bag icons — always visible. On mobile, collapses to hamburger at ~834px and the Apple logo centers.

**`sub-nav-frosted`** — Surface-specific nav that sticks below the global nav. Background `{colors.canvas-parchment}` at 80% opacity with backdrop-filter blur, creating a frosted-glass effect. Height 52px. Content on left: product category name ("iPhone", "Store", "Accessories") in `{typography.tagline}` (21px / 600). Content right: inline nav links in `{typography.button-utility}` (14px), ending in a persistent `{component.button-primary}` ("Buy") or a utility link.

### Buttons

**`button-primary`** — The signature Apple action. Background `{colors.primary}` (Action Blue #0066cc), text `{colors.on-primary}` in `{typography.body}` (SF Pro Text 17px / 400), rounded `{rounded.pill}` (full pill — capsule-shaped), padding 11px × 22px. The full-pill radius IS the brand action signal.
- Active state: `{component.button-primary-active}` — `transform: scale(0.95)` (the system-wide micro-interaction).
- Focus state: `{component.button-primary-focus}` — 2px solid `{colors.primary-focus}` outline.

**`button-secondary-pill`** — Used as the second CTA when two blue pills appear together ("Learn more" / "Buy"). Background transparent, text `{colors.primary}`, 1px solid `{colors.primary}` border, rounded `{rounded.pill}`, padding 11px × 22px. Reads as a "ghost pill."

**`button-dark-utility`** — Global nav actions (Sign In, Bag, language selector). Background `{colors.ink}` (#1d1d1f), text `{colors.on-dark}` in `{typography.button-utility}` (14px / 400 / -0.224px tracking), rounded `{rounded.sm}` (8px), padding 8px × 15px. Active state shrinks via `transform: scale(0.95)`.

**`button-pearl-capsule`** — Product-card secondary button. Background `{colors.surface-pearl}` (#fafafc), text `{colors.ink-muted-80}` in `{typography.caption}` (14px), 3px solid `{colors.divider-soft}` border (functions as a soft ring rather than a visible line), rounded `{rounded.md}` (11px), padding 8px × 14px.

**`button-store-hero`** — A larger primary CTA used on store hero surfaces. Same Action Blue + Paper White as `{component.button-primary}`, but with `{typography.button-large}` (18px / 300 — note the rare weight 300) and slightly more padding (14px × 28px). Used sparingly on the store landing.

**`button-icon-circular`** — Floats over photography. 44 × 44px, background `{colors.surface-chip-translucent}` at ~64% alpha, icon in `{colors.ink}`, rounded `{rounded.full}`. Used for carousel controls, close buttons, and in-image controls (product image thumbnails on the iPhone buy page).

**`text-link`** — Inline body links in `{colors.primary}` (Action Blue). Underlined or non-underlined per context.

**`text-link-on-dark`** — Inline body links on dark tiles in `{colors.primary-on-dark}` (Sky Link Blue #2997ff) — Action Blue would disappear against `{colors.surface-tile-1}`.

### Cards & Containers

**`product-tile-light`** — Full-bleed light tile. Background `{colors.canvas}` (white), text `{colors.ink}`, rounded `{rounded.none}` (0 — tiles touch edges), vertical padding `{spacing.section}` (80px). Centered stack: product name in `{typography.display-lg}` (40px / 600) → one-line tagline in `{typography.lead}` (28px / 400) → two `{component.button-primary}` CTAs ("Learn more" / "Buy") → product render resting on the surface with the system shadow.

**`product-tile-parchment`** — Same as `{component.product-tile-light}` but on `{colors.canvas-parchment}` (#f5f5f7). Used to break two consecutive white tiles.

**`product-tile-dark`** — Full-bleed dark tile. Background `{colors.surface-tile-1}` (#272729), text `{colors.on-dark}`, rounded `{rounded.none}`, vertical padding `{spacing.section}` (80px). Same content stack as the light tile but with `{component.text-link-on-dark}` for inline copy and `{component.button-primary}` (Action Blue still works on the dark surface). Used on the homepage product grid as the alternating dark band.

**`product-tile-dark-2`** — Variant on `{colors.surface-tile-2}` (#2a2a2c). Used where a dark tile sits directly above or below `{component.product-tile-dark}` to create the faintest separation through micro-step lightness change.

**`product-tile-dark-3`** — Variant on `{colors.surface-tile-3}` (#252527). Used at the bottom of the stack and in embedded video/player frames.

**`store-utility-card`** — Used in store grid and accessories grid. Background `{colors.canvas}` (white), 1px solid `{colors.hairline}` border, rounded `{rounded.lg}` (18px), padding `{spacing.lg}` (24px). Top: product image (1:1 crop with `{rounded.sm}` (8px) inner image radius). Below: product name in `{typography.body-strong}` (17px / 600), price in `{typography.body}` (17px / 400), and a `{component.text-link}` ("Buy" or "Learn more"). No shadow by default; product render itself carries the system product-shadow.

**`configurator-option-chip`** — Pill-shaped tappable cell used in the iPhone 17 Pro buy page. Background `{colors.canvas}`, text `{colors.ink}` in `{typography.caption}`, rounded `{rounded.pill}`, padding 12px × 16px. Contains a small product thumbnail + label + price delta. Arranged in a grid of 4–5 options per row.

**`configurator-option-chip-selected`** — Selected state. Border upgrades to 2px solid `{colors.primary-focus}`. Same shape, same content.

**`environment-quote-card`** — A photographic-canvas hero specific to the environment page. Dark photographic backdrop (mountain vista at dawn) with `{colors.surface-tile-1}` as the fallback color, centered white-text headline in `{typography.display-lg}` (40px), small green "Apple 2030" pictographic logo above the headline, single `{component.button-primary}` below. Padding `{spacing.section}` (80px).

**`floating-sticky-bar`** — Floats at the bottom of the viewport on the iPhone 17 Pro buy page during scroll. Background `{colors.canvas-parchment}` at 80% opacity with `backdrop-filter: blur(N)`, height 64px, padding 12px × 32px. Left: running price total in `{typography.body}`. Right: `{component.button-primary}` ("Add to Bag").

### Inputs & Forms

**`search-input`** — The accessories search input. Background `{colors.canvas}`, text `{colors.ink}` in `{typography.body}` (17px), 1px solid `rgba(0, 0, 0, 0.08)` border, rounded `{rounded.pill}` (full pill — search is also pill-shaped, matching the CTA grammar), padding 12px × 20px, height 44px. Leading icon: search glyph at 14px, muted tint.

Error and validation states were not surfaced in the analyzed pages.

### Footer

**`footer`** — Background `{colors.canvas-parchment}` (#f5f5f7), text `{colors.ink-muted-80}`. Link columns in `{typography.dense-link}` (17px / 400 / 2.41 line-height — the relaxed leading is what makes the dense columns scannable). Column headings in `{typography.caption-strong}` (14px / 600). Legal row at the very bottom in `{typography.fine-print}` (12px / 400) with `{colors.ink-muted-48}` text. Vertical padding 64px.

## Do's and Don'ts

### Do
- Use `{colors.primary}` (Action Blue #0066cc) for every interactive element — links, pill CTAs, focus signals — and nothing else. The single accent is non-negotiable.
- Set headlines in `{typography.hero-display}` or `{typography.display-lg}` with negative letter-spacing (`-0.28 → -0.374px`) to get the signature "Apple tight" cadence.
- Run body copy at `{typography.body}` (17px / 400 / 1.47 / -0.374px) — not 16px. The extra pixel defines the brand's reading pace.
- Alternate `{component.product-tile-light}` (or parchment) and `{component.product-tile-dark}` for full-bleed section rhythm. The color change IS the divider.
- Reserve `{rounded.pill}` for the primary blue CTA and any other element that should read as an "action" (configurator chips, search input, sticky bar CTA).
- Apply the single product-shadow (`rgba(0, 0, 0, 0.22) 3px 5px 30px`) only to product renders resting on a surface — never on cards, buttons, or text.
- Use `transform: scale(0.95)` as the active/press state on every button — it's the system-wide micro-interaction.
- Keep the global nav `{colors.surface-black}` (true black) — it's the only place pure black appears on most pages.

### Don't
- Don't introduce a second accent color; every "click me" signal is `{colors.primary}` (Action Blue).
- Don't add shadows to cards, buttons, or text — shadow is reserved for product imagery.
- Don't use gradients as decorative backgrounds; atmosphere comes from photography.
- Don't set body copy at weight 500 — Apple's ladder is 300 / 400 / 600 / 700, with 500 deliberately absent. Body is always 400; strong inline is 600; display is 600.
- Don't round full-bleed tiles — tiles are rectangular and edge-to-edge; the color change is the divider.
- Don't tighten line-height below 1.47 for body copy — the editorial leading is part of the brand.
- Don't mix radii grammars — use `{rounded.sm}` for compact utility, `{rounded.lg}` for utility cards, `{rounded.pill}` for pills, and nothing in between (except the rare `{rounded.md}` Pearl Button).
- Don't use `{colors.primary-on-dark}` (Sky Link Blue) on light surfaces — it's the dark-tile-only variant. Action Blue is for light surfaces.

## Responsive Behavior

### Breakpoints

| Name | Width | Key Changes |
|---|---|---|
| Small phone | ≤ 419px | Single-column tiles; sub-nav collapses to category name + primary CTA only; hero typography drops to 28px |
| Phone | 420–640px | Single-column stack; product renders scale to 80% of tile width; hero h1 drops to 34px |
| Large phone | 641–735px | Tiles transition to tighter padding (48px vertical vs 80px); fine-print wraps |
| Tablet portrait | 736–833px | Global nav collapses to hamburger; sub-nav hides category chips, keeps primary CTA |
| Tablet landscape | 834–1023px | Global nav returns fully expanded; 3-column utility grids become 2-column |
| Small desktop | 1024–1068px | Product tiles use 2/3 width with margin gutters; hero h1 stays at 40px |
| Desktop | 1069–1440px | Full layout; 4–5 column store grids; 1440px content max |
| Wide desktop | ≥ 1441px | Content locks at 1440px, margins absorb extra width |

The structural breakpoints that matter for agents: 1440px (content lock), 1068px (small-desktop), 833px (tablet landscape switch), 734px (tablet portrait), 640px (phone), 480px (small phone).

### Touch Targets
- Minimum 44 × 44px. `{component.button-primary}` lands at ~44 × 100px (with the full-pill radius making the visible hit area more generous than the label suggests).
- `{component.button-icon-circular}` is exactly 44 × 44px.
- Global nav utility links are smaller (~32 × 80px) — they deliberately sit at a tighter target because they're precision desktop actions, and the mobile hamburger replaces them at ≤ 833px.

### Collapsing Strategy
- **Global nav**: full horizontal link row on desktop → collapses to Apple logo + hamburger + bag icon at 834px and below.
- **Sub-nav**: category name + inline links + primary CTA → category name + primary CTA only at mobile; inline links move into a hamburger tray.
- **Product tiles**: stack from 2-column to 1-column at 834px; vertical padding tightens from 80px → 48px at small-phone.
- **Utility grids** (store, accessories): 5-col → 4-col (1440px) → 3-col (1068px) → 2-col (834px) → 1-col (640px).
- **Hero typography**: `{typography.hero-display}` (56px) → `{typography.display-lg}` (40px) at 1068px → 34px at 640px → 28px at 419px.

### Image Behavior
- All product imagery uses responsive `srcset` with breakpoint-matched crops.
- Hero photography may switch art direction at mobile (e.g., the environment page's vista crops to a taller aspect ratio on mobile, framing the subject differently).
- Product renders maintain their 1:1 or 4:3 aspect ratios across breakpoints; only scale changes.
- Lazy-loading is default; the above-fold hero loads eagerly.

## Iteration Guide

1. Focus on ONE component at a time. Reference its YAML key directly (`{component.product-tile-dark}`, `{component.search-input}`).
2. Variants of an existing component (`-active`, `-focus`, `-2`, `-3`) live as separate entries in `components:`.
3. Use `{token.refs}` everywhere — never inline hex.
4. Never document hover. Default and Active/Pressed states only.
5. Display headlines stay SF Pro Display 600 with negative letter-spacing. Body stays SF Pro Text 400 at 17px. The boundary is unbreakable.
6. The single drop-shadow (`rgba(0, 0, 0, 0.22) 3px 5px 30px`) is reserved for product photography only.
7. When in doubt about emphasis: alternate surface (light → dark tile) before adding chrome.

## Known Gaps

- Form validation and error states were not surfaced on the analyzed pages; only the neutral search input is documented.
- The homepage's embedded video/player frame uses `{colors.surface-black}`; interior player controls are not documented (they're a platform widget, not a web-design token).
- Some component imagery is dynamic (rotating product hero) and its specific copy varies per surface — component specs name the structure, not the rotating content.
- Dark-mode counterparts for store and accessories utility cards were not surfaced on the analyzed pages; the system documented is the daytime/light-dominant variant Apple ships by default.
- Atmospheric photography (environment page mountain vista) is a content asset, not a design token; the documented `{component.environment-quote-card}` describes the structural surface only.
- The exact backdrop-filter blur radius on `{component.sub-nav-frosted}` and `{component.floating-sticky-bar}` is platform-dependent; production CSS uses `saturate(180%) blur(20px)` as a typical baseline but the value isn't formalized as a token.

## App Icon

Generated, not hand-drawn: `swift Tools/MakeAppIcon.swift` re-renders `packaging/AppIcon.icns`
from SwiftUI (`ImageRenderer`), so the artwork stays a diffable source file.

- **Canvas** 1024 × 1024; body 824 × 824 `RoundedRectangle(cornerRadius: 185.4, style: .continuous)`
  — Apple's macOS icon grid and squircle.
- **Ground** graphite vertical gradient (white 0.30 → 0.10), a hairline top-lit border, one blurred
  specular ellipse along the top edge, and the standard soft drop shadow.
- **Mark** two concentric quota dials, 270° sweep starting at 135° (gap at the bottom): outer
  Ø540 / 94pt stroke = the 5-hour window, inner Ø302 / 70pt stroke = the weekly window. Both arcs
  are drawn as fraction **remaining**, the quantity `Tray.status` keys off, and are coloured by
  that same rule — outer 0.72 → `Tokens.green` #30D158, inner 0.30 → `Tokens.amber` #FF9F0A (the
  product's real moment: one window still healthy, the other running down). Tracks are black 0.22
  under white 0.11; fills carry a soft same-hue glow.
- Strokes are sized to survive the 32 px rung: at that size the icon reads as a green ring, which
  is the intended silhouette.

## Menu-Bar Item

`Sources/AccountTray/StatusBarGlyph.swift` composes one image — brand mark, then gauge — and the
status item is `.imageOnly`. One image rather than image + title: a `variableLength` item with both
has two independent width drivers, the same class of fight documented for the popover's window.

- **Layout** one row per provider, stacked: 10 pt mark · 3 pt gap · 24 × 4 pt bar, capsule ends
  (`radius = height / 2`), 11 pt row pitch. Claude on top, Codex under it — a fixed order, because
  a gauge whose rows swap places between refreshes cannot be read at a glance. Rows stack rather
  than run side by side because the menu bar is scarce horizontally and free vertically: the item
  is 37 pt wide whether it carries one provider or two. The bar is sized to sit beside the mark,
  not to be measured off — a menu-bar gauge is read as a proportion.
- **Marks** official brand symbols, carried as SVG path data in source and parsed by AppKit itself
  (`_NSSVGImageRep`) — no path parser, no bundled resource, and the artwork stays diffable, the
  same rule as `Tools/MakeAppIcon.swift`.
  - Claude (Wikimedia Commons, CC0) filled **#D97757**, the published brand value; deliberately
    **not** a template image and not theme-adaptive, because a brand mark that recolours with the
    system appearance stops being one. `ProviderInfo.of(.claude)` — the popover's chip — now
    carries the same hex; it had drifted to #C2613F.
  - OpenAI (Wikimedia Commons, public domain) for Codex. Monochrome by design, so unlike Claude's
    it *is* drawn against the appearance — `Tokens.text`, #F4F4F6 dark / #1D1D1F light. Following
    the appearance is what keeps this one on-brand.
- **Gauge** three stretches summing to 1 (`GlanceFormat.segments`), replacing the old `2%[+19]`
  text. Spend runs to `spent`; the clock's pace mark sits at `elapsed`; `lead` is where the two
  agree, `gap` is the disagreement, `tail` is what neither reached.

  | stretch | when behind pace | when ahead of pace |
  | --- | --- | --- |
  | `lead` | 0 → spend, `Tray.status(remaining:)` | 0 → pace mark, `Tray.status(remaining:)` |
  | `gap` | spend → pace, **`Tray.pace`** — headroom | pace → spend, `Tokens.red` — burning hot |
  | `tail` | pace → 1, `Tokens.track` | spend → 1, `Tokens.track` |

  `min`/`max` rather than a signed `elapsed − spent`: the signed form goes negative exactly when
  spending runs hot, which is when the gauge most has to stay readable.
- **`Tray.pace(remaining:_:)`** the headroom tint: `Tray.status` lifted toward white (55 % dark,
  45 % light), *not* faded with alpha. It has to read as the same fuel in a different state, and it
  has to survive on a translucent popover and on a menu bar whose ground is somebody's wallpaper —
  where an alpha-faded green just goes muddy. Derived from `status`, so the pale tint follows the
  bar into amber and red rather than being a fixed green.
- **Pace notch** 1 pt punched *clear* (blend mode `.clear`) at the lead/gap boundary, so the menu
  bar shows through. It exists because `Tray.status` is already red near exhaustion, where the two
  stretches would otherwise merge into one red bar and lose the pace mark. Suppressed when either
  side is under 2 pt — down there it reads as a nick in the cap, not a boundary.
- **Colour rule** unchanged from the meters and the app icon: keyed off the fraction **remaining**,
  green → amber → red, resolved through `Tokens` against the appearance read *inside* the
  `NSImage(size:flipped:)` handler. That handler re-runs per backing scale and per appearance, so
  the gauge follows a light/dark switch with no observer and stays crisp on Retina; `lockFocus`
  would bake one rasterization at one appearance.
- **Which window** each bar speaks for is the account's *binding window*
  (`GlanceFormat.reading`): any plan-wide window at 100 % — or Codex's `limit_reached` — draws a
  full bar (of several exhausted ones, the one resetting last); otherwise the most-used of 5h / 7d /
  30d, a tie going to the shorter. Claude's model-scoped "7d Sonnet" / "7d Opus" never drive it.
  The pace mark is placed against that window's own length. A fixed 5h bar drew an idle green gauge
  for an account whose week was gone — the one reading a quota gauge must never give.
  `limit_reached` is the one place the gauge and the popover meters knowingly differ: the gauge
  answers "can this account serve?" and takes the provider's verdict, so it draws full; the meters
  answer "how much of each window is used?" and keep the reported percentages. Faking 100 % into a
  meter would misstate a number the provider did report.
- **The numbers survive** as the button's `toolTip` and accessibility label — one reading per row,
  named by provider *and* window ("Claude Code 5h 11%[+22] · Codex 1w 100%[-40]"), because two
  anonymous bars leave the tooltip not saying which is which and VoiceOver not saying it at all, and
  a bar that can speak for 5h, 1w or 1m has to say which.
- **No data yet** falls back to the monochrome template gauge glyph, as before.

### Popover meters

`MeterBar` reads the same way when given a `pace`: the same three stretches, the same colours, the
same 1 pt boundary — punched with `.blendMode(.destinationOut)` inside a `.compositingGroup()`
rather than painted, because the popover's ground is translucent material and no "divider colour"
is right against it. A window that looks alarming in the menu bar has to look alarming when the
popover is opened to find out why. `RowVM.windows` carry each window's elapsed mark
(5h, 7d/1w, 30d/1m for Free ChatGPT plans). Antigravity shows active five-hour and weekly
limits for Gemini and Claude/GPT. When a weekly cap disables the five-hour limit for its pool,
the weekly meter carries the reset. The model fallback has no reset timestamp and stays the
plain two-part meter.

### Window titles and countdowns

The detail panel lists every window a provider reports, so each title has to be distinct. Titles
come from `WindowPeriod`: "5-hour window", "Daily window", "Weekly window", "Monthly window"; a
model-scoped window drops "window" and names its model — Claude's "Weekly · Sonnet" and
"Weekly · Opus" under the plain "Weekly window". The compact row still prints only the first two
windows ("5h", "1w" / "1m"). Countdowns switch to days past a day — "29d 8h", never "704h 33m" —
in the collapsed row's clock and in alert bodies alike.

### Banked resets (Codex)

Banked usage-limit resets are a spare the user holds, not a state that wants attention, so both
surfaces are quiet and both vanish when the count is zero or unreported.

- **Collapsed row** a `↺2` chip between the meters and the clock, in the plan chip's shape — 9.5 pt
  semibold monospaced, `Tokens.text2` on `Tokens.card`, 4 pt radius, `.fixedSize()` — with a
  "2 banked usage-limit resets" tooltip. Two digits and an "Active" pill still leave the line whole
  at 362 pt (`METER_OUT` sheet `windowed-rows-*`).
- **Detail panel** one row under the windows and above the credit balance, in the balance row's
  shape: "Banked resets" at 11.5 pt semibold left, "2 · next expires Oct 3" at 10.5 pt monospaced
  `Tokens.text2` right (`Tray.monthDay`). Not titled "Resets" — every window line above already
  reads "Resets …" for its own rollover. Without an expiry the figure is the count alone.
- No redeem action: redeeming is the CLI's `/usage` flow, and a button that spends a reset from a
  menu-bar popover is too easy to hit by accident.

### Extra-usage line

The detail footer reads extra usage as spend *against a ceiling* — "Extra **$3.20** / $50.00" — so
the row shows up the moment an account enables it, at $0.00, rather than only once money has been
spent. Both figures come from `Tray.money` — comma-grouped and pinned to en_US_POSIX, so the money
column reads the same on every machine and never swaps its separators — and both runs are 10.5 pt
monospaced: the spend carries
`Tokens.amber` at bold, the ceiling stays regular in `Tokens.text2`. Hierarchy comes from weight and
colour, never from a font-family change — a proportional number beside a mono one reads as a glyph
bug. No proximity tint: `Tray.status` would recolour the spend away from amber, and the ceiling is a
billing cap, not a quota window. When the provider reports no `monthly_limit` the line falls back to
the spend alone, and a zero spend with no ceiling shows nothing. The footer's actions are
`.fixedSize()`, so the longer line squeezes the spacer rather than wrapping "Manage plan". Past the
point where the spacer is already at its minimum — four-digit money either side of the slash, which
grouping the thousands brings closer — the caption and the money run are separate `Text`s so that
the *caption* is what gives way: it is tail-truncated at low layout priority while the figures stay
whole and `.fixedSize()`. "Extra" is recoverable from the row and from the amber glyph beside it;
"$1,23…" is not. Without the split the line wrapped, orphaning the "/" at the end of the first row
and growing the footer taller than every other account's.

### The spend line (API keys)

An API key's metered spend is *not* the footer's overage line. It gets a row of its own, directly
under the credit balance and in the same shape — label left at 11.5 pt semibold, figure right at
13 pt monospaced — reading "Spend · month **$12.40** / $100.00" or "Spend · total **$4.50**", the
caption coming from the provider (`ExtraUsage.label`) and the ceiling trailing in `Tokens.text2`.
Two reasons it is not in the footer: with a ceiling the line is too long to sit beside "Manage plan"
at 362 pt and pushes the figure onto a second line, and the amber has to go. Amber is the *overage*
colour and only that — money spent through an API key is the point of the key, not a state worth
alarming about, and a row that cries wolf at ordinary spend teaches the eye to ignore the one row
that means it. So the figure is bold in `Tokens.text`, `Tokens.green` stays the balance's, and the
warning glyph is suppressed. Collapsed, the same reading appears as the row's single monospaced
line, in the shape DeepSeek's "credits … · pay-as-you-go" line already established — but only for a
row that has no balance to lead with. A provider that reports both (Vercel AI Gateway always, an
OpenRouter management key) collapses to the *balance* line: it is the more actionable headline, and
"pay-as-you-go" already says there is metered spend behind it. The spend figure is then in the
expanded panel only, directly under the balance.

### The unavailable line

A credential that is valid but not *entitled* to a reading — an ordinary Anthropic or OpenAI key,
which cannot see spend; an OpenRouter inference key, which cannot see the balance — prints one quiet
sentence in `Tokens.text2` where the meters would be ("Usage needs an admin API key"). It is printed
**once**: when the collapsed line is already carrying that sentence, the expanded panel drops it
rather than saying the same thing twice in one row, so an ordinary Anthropic key's panel is just the
footer. The panel's `key`-glyph note in `Tokens.text3` is for the rows whose collapsed line is
showing something else — a `.spend` or `.balance` row that also has a sentence to make, such as an
OpenRouter inference key with spend on it. Deliberately the least conspicuous line
in the row: nothing is broken, nothing will change until the user swaps the key, and it must not be
mistaken for the amber `.failed` row ("unavailable — retrying"), which reports trouble of a kind
this one does not.

### The sign-in-again line

A row whose grant only a new sign-in can fix (`RowVM.Kind.needsLogin`, chosen by
`FetchFailure.needsLogin`) is a different state from `.failed`, which the next refresh may clear by
itself. The causes are a rejected refresh token (Claude, Codex, Antigravity), an Antigravity grant
minted by Gemini CLI's client (`clientID == nil`), a quota that every RPC denies, a token still
refused after recovery, or a revoked API key. A Codex token is not judged on its first 401: the
CLI's account first adopts `auth.json` (and is never marked signed out, because an idle CLI's
token expiring is the CLI's to refresh), and any other account refreshes once. The collapsed line
reads "signed out" for an OAuth account and "key rejected" for an API key (`RowVM.needsLoginText`),
in amber with a person-badge glyph. It carries one trailing `Tokens.accent` action, "Sign in again",
which opens the add panel preset to the row's provider. Signing in or pasting a key for the same
email replaces the stored credential in place. `.failed` says "unavailable — retrying" and has no action,
because nothing the user can do will fix it sooner.

### The refreshed-by-switchyard line

A [router-owned](docs/CONFIG.md#refreshed-by-switchyard-router-owned-accounts) account whose stored
token was refused (`RowVM.Kind.routerOwned`) reads "refreshed by switchyard · usage unavailable here"
with an `arrow.triangle.2.circlepath` glyph, in `Tokens.text2` like the unavailable line. When
switchyard refused the account's delegation, the same line carries the router's own reason,
"switchyard: delegation revoked", and the tooltip says AccountTray asks again at most once an hour. It has no
action and no amber: the login is live in the router, a sign-in here would mint a grant the router
never sees, and the next refresh will not change it. The tooltip and accessibility label carry the
full sentence. The mark itself is a mini switch, "Refreshed by switchyard", under each Codex and
Antigravity account in Settings, indented to the account's text column. A marked Codex account
keeps **Use** when `switchyard` is configured (it installs the switchyard delegation); without it,
and on Antigravity, a marked account shows no **Use**.

### Add-account email suggestions

The email field offers the addresses existing accounts already use, through the system completion
menu (`textInputSuggestions`, macOS 15+), not a custom-drawn dropdown: the panel sits in a fixed-size
Settings window, and a list of our own would either be clipped by it or need to resize it — the
resize path is where the `NSHostingController` crashes live. Rows are the bare address, in the
system menu's own style. An address the chosen provider already has is left out rather than shown disabled:
picking it would re-authenticate that account, not add one. Below macOS 15 the field is unchanged.

The section asks for **EMAIL** on a browser provider and **LABEL** on an API-key provider, with
the same name on the accessible input. The selected provider's name stays right-aligned in that
section header, so the destination is visible while typing even if its card has scrolled away.
Applying a deep-link preset scrolls its card into the fixed-height list, on first appearance and
on every subsequent link. Continue is a native disabled button until the trimmed input is ready;
its half-opacity appearance and Accessibility enabled state agree.

### Accessible actions and confirmations

Toolbar icons, an inactive account's Use, Settings removal, and flow Back are native Buttons with
explicit accessible names. Their existing sizes, fills and hover treatment stay in the token
system; toolbar press feedback comes from ButtonStyle rather than an overlapping gesture.
Use and removal still open their respective confirmations before any credential changes.

The shared switch/sign-out card uses `Tokens.confirmation`, an opaque #28282B dark / #F9F9FB
light surface. Material belongs to the popover underneath and the scrim belongs outside the card;
account content must never compete with the target identity and explanatory text inside it.
The status item exposes `statusbar.item`, and confirmation buttons expose action-specific
identifiers such as `switchAccount.cancel` and `switchAccount.confirm`. Settings exposes the
refresh interval field and Done button so automation can verify that Apply persists the value.

### Configuration recovery

A failed config read replaces the popover's account list with a quiet amber explanation and a
Settings action. Settings leads with the error, selectable source path and **Reload configuration**.
Apply, account addition/removal, and quota-alert changes pause until reload succeeds. The original
file survives unchanged; there is no default-config save or reset action in this state. After the
file is repaired, reload restores its accounts and preferences and updates the interval field.

### Compact quota identity and recovery

The ordinary row clock still describes its short window. Once a plan-wide window is exhausted,
the clock follows the latest exhausted reset instead; if any blocker has no reset, the countdown
is omitted. A tooltip and accessible label name the chosen window. Model-only limits do not
replace a healthy plan-wide clock.

When the two visible meters share a duration but have different scopes, a quiet 9.5pt semibold
caption names each pool (Gemini / Claude + GPT) above its duration, bar and percentage. This adds
one intentional line instead of squeezing long pool names between two meters and the clock.
Full duration and scope stay in the tooltip and accessible reading, and the expanded titles keep
their existing wording. Already-distinct 5h / 1w labels keep their familiar single-line shape.

### Usage window header

The header carries the range picker — Today · 7 days · 30 days · All — as a native small segmented
control, `.fixedSize()`, right-aligned before the Rescan slot: a system control, not a custom-drawn
one, so it takes the accent and appearance on its own. "since Mar 18, 2025" shows only under All; a
bounded range already names its span. While the last scan's persisted numbers are on screen and a
refresh runs, the trailing slot reads "Updating…" in `Tokens.text3` beside the small spinner —
quiet, because the figures are already useful; the file count "412/3,180" is kept for the first,
empty-window scan only. A range with no sessions says so in one `Tokens.text3` line under
"BY AGENT CLI" rather than leaving an empty column under zero heroes.

The CLI card header spells out **subagent run(s)** beside its top-level session count. Cost
captions name **unpriced runs**, including both sessions and separately logged subagent runs;
the hero uses the same denominator. The footnote explains that convention once alongside the
existing difference between Claude's embedded subagent turns and Codex's separate transcripts.

### Reviewing it

`METER_OUT=<dir> swift test --filter MeterBarTests` writes both the meter sheet and the detail
footer's extra-usage states (disabled / zero spend / with limit / near limit / no limit) at the real
popover width, in both appearances — the popover is transient, and no live account sits in the
enabled-but-unspent state on demand. `GLYPH_OUT=<dir> swift test --filter StatusBarGlyphTests` writes the states × both appearances at
8×; `GLYPH_CASES="live=11,0.31"` renders specific readings instead. The status item can be parked
where the menu bar has no room for it — under the notch, or behind the frontmost app's menu titles
— and is then not screenshottable at all, so the PNG sheet is the only reliable look at it.
