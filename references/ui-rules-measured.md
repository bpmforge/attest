# Measured UI rules (review checklist add-on)

Every rule here has a number or a yes/no check, so a review can mark it pass or fail.
Cite the rule ID on each finding (for example `[SP-2] gaps inside a group equal gaps between groups`).
Severity is a default. Raise it when the rule breaks the primary task.

Sources: short UI/UX explainer videos collected 2026-11-30 (designmotionhq "UI geometry" and "UX Engine" series, @motion_ui_interface "UX laws in action" part 4, a perceived-performance and a drag-and-drop explainer). The laws come with their original research: Iyengar & Lepper 2000 (choice), Benway & Lane 1998 (banner blindness), Palmer & Rock 1994 (uniform connectedness), Parkinson 1955.

## SP: Spacing

| ID | Rule | Check | Default severity |
|---|---|---|---|
| SP-1 | Every gap, padding and margin comes from one scale: 4, 8, 16, 24, 32, 48 (64, 96 for page-level). No 13, 15, 19. | Grep the styles for spacing values off the scale (Tailwind: `*-1.5`, `*-2.5`, `*-3.5`, `*-[Npx]`). Measure 3 cards in the live UI. | Medium |
| SP-2 | Space inside a group is smaller than space between groups (about 8 inside, 24 to 32 between). Label to field is 8. | On each form and card, compare the label-to-field gap with the field-to-next-label gap. Equal gaps fail. | Medium |
| SP-3 | One screen uses about three spacing values: tight 8, default 16, section 32. | Count the distinct gaps on one screen. More than 5 fails. | Nit (Medium when more than 7) |
| SP-4 | Padding follows the type size: a 16 px label gets 8 to 12 px of padding, and a 48 px title gets about 32 px of space below it. | Check the gap under the page title and the padding on buttons. | Nit |
| SP-5 | Edges land on the 8 px grid. | Screenshot with an 8 px grid overlay. Spot-check `y % 8` on card edges. | Nit |

## TY: Type

| ID | Rule | Check | Default severity |
|---|---|---|---|
| TY-1 | Font sizes come from one ratio (for example 16 × 1.25 gives 16, 20, 25, 31, 39). Use 4 or 5 sizes per screen. | Collect the computed font sizes on one screen. Fail if there are more than 6, or two sizes 1 to 2 px apart. | Medium |
| TY-2 | Body text is at least 16 px on the web. Smaller sizes are only for labels and captions, never for paragraphs. | Paragraph font-size is 16 or more. | Medium |
| TY-3 | Line height is about 1.5 for body text and about 1.2 for headings. | Computed line-height ÷ font-size. | Nit |
| TY-4 | Use two weights: regular for text, semibold for what leads. | Count the distinct font-weights. More than 3 fails. | Nit |
| TY-5 | Numbers in tables and KPIs use tabular figures. | `font-variant-numeric: tabular-nums` on numeric columns. | Nit |

## TG: Touch targets

| ID | Rule | Check | Default severity |
|---|---|---|---|
| TG-1 | The hit area is 44 × 44 pt on iOS and 48 × 48 dp on Android, even when the icon is 20 px. WCAG 2.2 sets 24 × 24 as the hard floor. | Measure the bounding box of every icon button at 375 wide. Under 24 is High, under 44 is Medium. | High / Medium |

## IN: Text inputs

| ID | Rule | Check | Default severity |
|---|---|---|---|
| IN-1 | The label sits outside the field. A placeholder is never the label. | Every input has a visible `<label>`. | High |
| IN-2 | Inputs are 44 px tall with 16 px text. Below 16 px, iOS Safari zooms the page on focus. | Computed height and font-size. | Medium |
| IN-3 | Focus shows a 2 px ring in the accent colour with an offset, not only a change of border shade. | Tab into each field. | High |
| IN-4 | The resting border has at least 3:1 contrast against the background. | Contrast of border-color against the surface. | High (WCAG 1.4.11) |
| IN-5 | An error appears under the field with an icon. The border turns red only after the person leaves the field, never while they type. | Type an invalid value, then tab out. | Medium |
| IN-6 | The input has the right `type` and `autocomplete` (email, one-time-code, and so on). | Inspect the attributes. | Medium |

## LW: Laws of perception

| ID | Rule | Check | Default severity |
|---|---|---|---|
| LW-1 Closure | In a horizontal scroller, the next card peeks in (about 30% of it, or 48 px or more) so the cut edge shows there is more. | Every overflow-x row at 375 wide shows a cut card. | Medium |
| LW-2 Figure-ground | A modal dims the page behind it (about 70% backdrop, page contrast down to about 2.5:1) but keeps it visible. Use one backdrop token across the app. | List the backdrop values. Fail when there is no backdrop, more than one value, or the page disappears (95% or more). | Medium |
| LW-3 Banner blindness | Important warnings (expiry, data loss, broken connection) are styled as content in the flow, with an action button. They are not bright strips or ad-like boxes at the top. | Find every top-of-page strip or banner. Each one that carries a must-act message fails. | High |
| LW-4 Parkinson | Fill in what you already know: lookups, defaults, detection, autocomplete. Count the keystrokes for the main form. | Keystrokes before and after. Flag any field the system could infer. | Medium |
| LW-5 Connectedness | The steps of a flow are joined by a line or track (stepper, timeline, checklist), not shown as loose items. | Every multi-step flow. | Nit (Medium in onboarding) |
| LW-6 Choice overload | Show few options up front: about 3 to 6 primary controls, the rest behind "More" or "+ Filter". | Count the controls above the first result. Fail when there are more than 8 or the first result is below the fold at 1440 × 900. | High on list pages |

## HI: Hierarchy and the generated look

| ID | Rule | Check | Default severity |
|---|---|---|---|
| HI-1 | One primary action per view. Submit and Cancel must not look the same. | Count the filled buttons per view. | Medium |
| HI-2 | KPI rows have one primary metric (big) and the rest secondary (small), not N identical cards. | Visual check. | Medium |
| HI-3 | Use one flat accent. No decorative gradients, no pastel icon tile per card. Colour must mean something. | Grep for gradients. Count the decorative colours. | Medium |
| HI-4 | Use hairline borders. Smaller parts get a tighter radius. A shadow only on what floats above the page (menu, dialog). | Count the shadowed elements at rest. | Nit |
| HI-5 | No placeholder copy ("Welcome back 👋") and no numbers without a shape: name the period, use a sparkline or a delta with a baseline. | Visual and content check. | Medium |

## ST: States and feedback

| ID | Rule | Check | Default severity |
|---|---|---|---|
| ST-1 | Every data view has loading, empty and error states. Empty has an action. Error has a retry. | Force each state. | High |
| ST-2 | Loading shows a skeleton of the layout, not a blank page or a lone spinner. | Throttle the network. | Medium |
| ST-3 | Optimistic UI: reversible actions show success at once and roll back on failure. | Click with the network throttled. | Nit |
| ST-4 | Progress is honest: a percentage or time left, front-loaded speed, never a spinner for a task over 2 s. | Run a long task. | Medium |
| ST-5 | Destructive actions offer undo, or a confirmation that names what will be lost. | Delete something. | High |
| ST-6 | A drop zone reacts before the drop (border, glow, copy change). Each file has its own progress and retry. One failure never blocks the others. Show a thumbnail, type and size as proof of receipt. | Drag 3 files, one invalid. | Medium |

## RS: Responsive

| ID | Rule | Check | Default severity |
|---|---|---|---|
| RS-1 | The layout holds under 640 px with no horizontal page scroll and no text running past its container. | 375 × 812 screenshot. Check that `scrollWidth` is not greater than `clientWidth`. | High |

## Reporting

- Rank P0 first. Every finding names its rule ID, the screen, the measured value and the target.
- Attach a before screenshot. Where the fix is visual, attach a mockup of the change.

## WG: Web interface guidelines (cross-check)

Source: Vercel's Web Interface Guidelines (github.com/vercel-labs/web-interface-guidelines, read 2026-11-30). It is a living list of about 100 rules. These are the ones not already covered above, in our own words. Read the source for the full list, and skip its "Vercel-specific" copywriting section unless the project's voice guide agrees.

| ID | Rule | Check | Default severity |
|---|---|---|---|
| WG-1 | State lives in the URL: filters, tabs, paging, expanded panels. Back/Forward and refresh restore it, including scroll position. | Set a filter, refresh, go Back. | Medium |
| WG-2 | Links are `<a>`, so Cmd-click and middle-click work. Never a `<button>` or `<div>` that navigates. | Cmd-click every nav item and row link. | Medium |
| WG-3 | A loading button keeps its label and adds an indicator. Spinners and skeletons wait about 150 to 300 ms before showing and then stay at least 300 to 500 ms, so there is no flicker. | Fast and slow network. | Nit |
| WG-4 | Submit stays enabled until submission starts. Don't block keystrokes. Errors sit next to the field, and the first error gets focus on submit. Warn before leaving with unsaved changes. | Submit an empty form, then navigate away mid-edit. | Medium |
| WG-5 | Menu items that open more input, and in-progress labels, end with an ellipsis ("Rename…", "Saving…"). Use the … character. | Grep for `...` in UI strings. | Nit |
| WG-6 | Labels are specific ("Save API key", not "Continue"). Error copy says how to fix it. | Read every button and error. | Medium |
| WG-7 | Animate only `transform` and `opacity`. Never `transition: all`. Honour `prefers-reduced-motion`. Animations can be interrupted. | Grep for `transition: all` and `transition-all`. | Medium |
| WG-8 | Status is never shown by colour alone: pair it with text or an icon. Charts use colour-blind-safe palettes. | Greyscale screenshot. | High |
| WG-9 | `color-scheme` matches the theme (scrollbars, native controls). `<meta name="theme-color">` matches the page background. Native `<select>` has an explicit background and text colour. | Inspect `<html>` and `<head>`. | Nit |
| WG-10 | Mobile basics: `touch-action: manipulation` on controls, safe-area insets, `overscroll-behavior: contain` in drawers and modals, never disable zoom. | Inspect the CSS, test on a phone. | Nit |
| WG-11 | Async updates (toasts, inline validation, live counts) go through a polite `aria-live` region. Every icon-only button has an `aria-label`. There is a skip link and an ordered h1 to h6. | Accessibility tree. | High |
| WG-12 | Nested radii: a child's radius is no larger than its parent's and the curves are concentric. Hover, active and focus states have more contrast than rest. | Visual check. | Nit |
| WG-13 | Long lists are virtualised (or use `content-visibility: auto`). Mutations complete in under 500 ms or show optimistic state. | Profile a 1,000-row list. | Medium |

## GL: The generated look (template chrome)

Source: the frontend-design skill (Anthropic) and Taste Skill (MIT, tasteskill 2.5.1), read 2026-11-30. All of these are fine as deliberate choices. They fail only when they show up by default, whatever the subject.

| ID | Rule | Check | Default severity |
|---|---|---|---|
| GL-1 | No accent on a single word in a headline (one word in a colour, italic or bold). | Visual check of headings. | Nit |
| GL-2 | No tracked-out ALL-CAPS eyebrow label above every heading. Labels exist only when they carry information. | Grep `uppercase` plus `tracking-`, and count the eyebrows. | Nit |
| GL-3 | Structure carries meaning: numbered markers (01 / 02) only for real sequences, and dividers and outlines only where they group things. | Visual check. | Nit |
| GL-4 | Not every link or button ends in "→", and meta lines aren't all "A · B · C". | Count the patterns per screen. Flag more than 3. | Nit |
| GL-5 | One system: one primary and one secondary button style, one card style, one radius scale, one link look, and boxes at most two deep. | List the button and card variants in use. Count the nesting depth. | Medium |
| GL-6 | Motion only when it answers an action or is the one orchestrated moment. No fade-up on every section, no hover lift on every card, nothing moving because the page scrolled. | Scroll and hover each page. | Medium |
| GL-7 | Copy: a button is a verb plus an object, an action keeps its name through the flow ("Publish" leads to "Published"), things are named in the user's terms (notifications, not webhook config), and errors don't apologise and say how to fix the problem. | Read the buttons, toasts and errors. | Medium |
| GL-8 | Lines of body text are under 80 characters. | Measure the paragraph `max-width` in `ch`. | Nit |
| GL-9 | Left and right content edges are equal, and every block sits on the wrap or grid lines. | 1440 screenshot with column guides. | Nit |
| GL-10 | Taps: targets outside running text are 44 px tall and at least 8 px from the next target. Nothing goes off screen or overlaps at 320 px wide. | Automated check (CK-1). | High |

## LX: Further laws of UX

Source: lawsofux.com (read 2026-11-30). LW-1 to LW-6 above cover closure, figure-ground, banner blindness, Parkinson, connectedness and choice.

| ID | Rule | Check | Default severity |
|---|---|---|---|
| LX-1 Doherty | The system answers within 400 ms. Over 400 ms, show immediate feedback (optimistic state, skeleton, progress). | Time the main interactions. | Medium |
| LX-2 Fitts | The primary action is big and close to where the hand or eye already is. Destructive actions are small and far from it. | Visual check of the action placement. | Medium |
| LX-3 Jakob | Use the conventions people know (logo goes home, search at the top, settings under the account, tables sort on header click). Every departure is justified. | List the departures. | Nit |
| LX-4 Von Restorff | Exactly one thing per view is visually different: the thing to notice or do. When everything is highlighted, nothing is. | Count the emphasised items per view. | Medium |
| LX-5 Miller / chunking | Navigation and option groups have 7 ± 2 items or are chunked. Long IDs and numbers are chunked (for example `a1b2 c3d4`). | Count the nav items per group. | Nit |
| LX-6 Goal-gradient / Zeigarnik | Multi-step setup shows progress ("3 of 5") and the unfinished step, and pre-credits the steps the system did itself. | Onboarding check. | Nit |
| LX-7 Peak-end | The end of every flow is designed: a clear success state with the next step, not a silent reset. | Finish each main flow. | Medium |
| LX-8 Tesler / Postel | Move complexity into the system and accept input liberally: trim spaces, accept pasted URLs or IDs in any common form, and normalise case. | Paste messy input into each field. | Medium |
| LX-9 Serial position | The most important nav items sit first and last, and the middle holds the least used. | Nav order versus usage. | Nit |
| LX-10 Proximity / common region / similarity | Things that belong together are close, share a container or look alike. Unrelated things must not share a container. | Visual check (pairs with SP-2). | Medium |

## DT: Data tables

Source: Elastic UI table layout guidelines and common data-table practice (read 2026-11-30).

| ID | Rule | Check | Default severity |
|---|---|---|---|
| DT-1 | Align text left, numbers and money right (with tabular figures), booleans and icons centred, actions right. | Inspect each column. | Medium |
| DT-2 | Never wrap or truncate numbers, money, dates, short IDs or status badges. Long text may wrap. Truncate only after about 4 lines, and always with a way to see it all. | Narrow the window to 1024. | Medium |
| DT-3 | Size columns from their content: fixed width for icons and toggles, min-width for the longest known badge, a max-width on free text so one long value can't push the rest off screen. | Load the longest real value. | Medium |
| DT-4 | Headers are short and never truncated. Extra meaning goes in a help icon. The header stays visible on long tables (sticky). | Scroll a 100-row table. | Medium |
| DT-5 | The row actions column is last and stays visible when the table scrolls sideways. | Scroll sideways. | Nit |
| DT-6 | Tables scroll inside their own container on small screens. A data table doesn't collapse into cards unless it has 3 columns or fewer. | 400 px viewport. | Medium |
| DT-7 | Lists over a few hundred rows are paged or virtualised. Sort and filter state is in the URL (WG-1). | Load 1,000 rows. | Medium |

## DK: Dark theme

Source: common dark-theme practice (Material dark theme guidance, Apple HIG), from memory. The Material page doesn't render without JavaScript, so the numbers weren't re-checked this round.

| ID | Rule | Check | Default severity |
|---|---|---|---|
| DK-1 | The base surface is a dark grey (about #121212 or a brand-tinted equivalent), not pure #000. | Background token. | Nit |
| DK-2 | Elevation shows as lighter surfaces, not shadows. Each raised level is one step lighter. | Compare the surface tokens. | Nit |
| DK-3 | Accent and status colours are desaturated and lightened for dark grounds and still reach 4.5:1 (text) or 3:1 (UI) on every surface they sit on, including tinted badges. | Contrast test per surface. | High |
| DK-4 | Text uses three emphasis levels (about 87%, 60% and 38% white, or equivalent tokens). Disabled is the only level allowed below AA. | Token audit. | Medium |
| DK-5 | Both themes are reviewed: every screenshot is taken in light and dark. | Review evidence. | Medium |

## CK: Make it checkable

Source: Taste Skill's headless-browser checker and the pinned snapshot in Vercel's web-design-guidelines skill.

| ID | Rule | Check | Default severity |
|---|---|---|---|
| CK-1 | Rules that can be measured are measured by a script, not by eye. A headless-browser pass at 1440, 1024, 768, 390 and 320 reports PASS or FAIL per rule ID: SP-1 off-scale gaps, TY-1 font-size count, TG-1 and GL-10 tap size and spacing, IN-2 input font size, RS-1 overflow, DT-2 wrapped numbers, LW-6 controls above the first row. | Script output attached to the review. | Process |
| CK-2 | External rule sets are pinned: the source URL, commit and date, plus a hash, so a review says which version it checked against. | The reference header. | Process |
| CK-3 | Each finding carries: rule ID, screen, measured value, target, a before screenshot and, for visual fixes, a mockup. Rank P0 first. | Report format. | Process |

## AI: Features driven by AI

Source: Amershi et al., "Guidelines for Human-AI Interaction" (Microsoft, CHI 2019, 18 guidelines; HAX Toolkit), in our own words.

| ID | Rule | Check | Default severity |
|---|---|---|---|
| AI-1 | Say what the AI can do and how well: scope, a measured accuracy or confidence, and where it is weak. | Find the capability text and the accuracy figure. | Medium |
| AI-2 | Show why: every AI output links to its evidence (the code lines, the rule, the model and version). | Open 3 AI findings. | High |
| AI-3 | AI output is easy to dismiss and easy to correct, and the correction is kept and used later. | Dismiss a finding, then re-run it. | Medium |
| AI-4 | When in doubt, the AI scopes down: it says "not sure" or "not checked" rather than guessing. Low-confidence output looks different from confirmed output. | Compare low and high confidence in the UI. | Medium |
| AI-5 | Say what an action will do before it happens (what leaves the network, what gets changed) and offer global controls (turn the AI off, local only). | Read the action and settings copy. | High |
| AI-6 | Tell people when the AI's behaviour changes (new model, new rules, changed thresholds). | Changelog and notices. | Nit |

## NN: Heuristics not covered above

Source: Nielsen's 10 usability heuristics. The other eight are already covered by ST, WG, LX and GL.

| ID | Rule | Check | Default severity |
|---|---|---|---|
| NN-1 | Recognition over recall: recent items, saved views, visible options and a command palette, so people never have to retype IDs or remember paths. | Count the places that ask for typed IDs or paths. | Medium |
| NN-2 | Visibility of system status: background work (sync, scan, AI run) shows its state and age wherever its results appear ("as of 12:34, scanning…"). | Check every data view for a freshness or status line. | Medium |
