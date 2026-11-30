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
