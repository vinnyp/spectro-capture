# SpectroCapture design system

Approved by the owner on 2026-12-29, under the name Specimen drawer. It sets how the app looks. The [PRDs](../product/README.md) set what each screen shows, says and does, and win wherever the two differ. How scanning and browsing fit together is [ADR-0004](../decisions/README.md)'s question; nothing here answers it.

- [`tokens.json`](tokens.json) — every color (light and dark), type style, spacing step, size and corner radius, by the names used below
- [`marks/`](marks) — the twelve marks and three row states, as SVG
- [`fonts/`](fonts) — Newsreader and Instrument Sans, with their SIL Open Font License texts
- [Light](preview-light.png) and [dark](preview-dark.png) previews of every component, with invented sample swatches

![Every component in light mode](preview-light.png)

SpectroCapture is a Mac app for scanning a whole physical color collection in one sitting. It looks like a specimen drawer: deep green cabinet, white paper tags, and samples laid out on plain ground. It treats a collection as something worth keeping.

## The one rule

**Color frames the work; it never touches a swatch.** Green and red belong to the cabinet, the tag and the scan button. Everything directly around a measured color is pure white or gray, because a tinted ground changes how the swatch looks.

## Color

- Use `drawer` for the sidebar and window frame, with `on-drawer` text. It is what people will recognize the app by.
- Use `sage` behind the current swatch's tag, and `tag` for the tag itself.
- Put chips only on `content`, `surround` or `selection`. These three have no tint in either theme. Never put a chip on `sage` or `drawer`.
- Set text in `ink`, and secondary text in `ink-2`.
- Use `action` for one primary button per view, and for the tag's eyelet. Nothing else is red.
- Use `leaf` for row-state icons and filled counter steps, always small and beside a word.
- Use `caution` only for a failed scan, a halt or a destructive confirmation. It is ochre, so trouble never looks like the scan button.
- Do not use the system accent color for selection, focus or buttons. It could be any color, and it would sit beside the swatches.
- Use opaque surfaces. A translucent macOS material lets the desktop picture tint the window.

## Type

- Newsreader, a serif, sets the names of things: codes on the tag, swatch names, collection titles, notice headlines.
- Instrument Sans sets everything a person reads quickly or repeatedly: tables, buttons, labels, body copy.
- `scan-code` must be readable by someone standing at a table. It uses Newsreader's small-size cut at weight 600, because the display cut's thin strokes fade at a distance. Never set it lighter or smaller than the token.
- In tables, set codes in Instrument Sans at weight 600, not in the serif.
- Use tabular digits for every number. Nothing goes below 12 px.
- Both typefaces are free under the SIL Open Font License. Their files and licenses are in `fonts/` and ship inside the app.

## Space and shape

- The tag has two clipped corners and a red eyelet on its left. Only the current swatch gets one.
- Chips are square: `radius-chip`. Controls use `radius-control`, and notices use `radius-panel`.
- Step spacing through `space-1` to `space-8`. Table rows are `row` high.
- Do not use shadows. Separate areas with surface changes and `line`.
- Do not add wood grain, paper texture, string or stitching. The clipped tag is enough.

## Motion and sound

- Never animate a color. A fade between two swatches shows colors nobody measured.
- Do not slide or bounce anything during capture. The person is looking at the instrument, and movement at the edge of vision pulls them away.
- Give accepted sample, saved row, rejected press and failed scan four different sounds. The screen confirms each sound; it never replaces it.

## Icons and marks

- Use the twelve marks and three row states supplied here, exactly as drawn. Every one can be told apart without color.
- For ordinary commands such as search, filter and export, use Apple's SF Symbols at regular weight in `ink`.
- Use no emoji.

## Words

- The PRD copy files own every word the app shows. Copy them exactly: “Light got in — try again”, “Pick up where you left off”, “There's nothing to scan in this collection yet”.
- The voice is plain and calm. It says what happened, what to do, and what is safe: “Your samples so far are safe.”
- Speak to the person as “you”. Use “swatch”, not “item” or “record”. Use sentence case. Use no exclamation marks.
- App copy spells it “colour”, as the copy files do.

## Native controls

Use standard macOS controls for the toolbar, menus, text fields, search, sheets and settings. Apply these tokens to them and add nothing. Build a custom component only for what macOS has no control for: chips, marks, the counter, the swatch tag and the simulated indicator.

## Accessibility

Text meets at least 4.5:1 contrast on the surfaces its token names, and icons, control borders and focus rings meet 3:1, in both themes. Focus is a solid 2 px ring: `ink` everywhere, `on-drawer` on the sidebar.

## Components

### Current swatch

Tells the person which swatch to pick up next, on a paper tag like one in a specimen drawer.

- Make the Swatch Code the largest thing on screen. It is matched against a printed label from a distance.
- Order the tag code, name, counter. Put the trigger, position and tallies beside it, off the tag.
- Use the tag for the current swatch only. A second tag on screen would leave the person unsure which to pick up.
- Show no color chip on the tag. `sage` surrounds it, and chips belong on neutral ground.
- When the row advances, change the tag's text in place. Do not slide a new tag in.
- This is a block, not a window layout. Where it sits is decided when the owner chooses between the two capture prototypes.
- Label the trigger “Scan”, as Capture Mode §12 fixes it (fence F79).

### Sample counter

Shows which sample of the current swatch is next.

- Draw one block per sample, from 1 to 5. Fill a block with `leaf` only when its sample has been accepted.
- Half-fill the block while a scan is running. Do not animate it: the instrument sets the pace and the app can't predict it.
- Outline the block in `caution` with a cross when a scan fails. The accepted blocks stay filled.
- When a sample is being taken again, empty its own block and leave the others filled.
- Pair each change with its sound. The counter is the second sense, not the only one.

### Samples

Shows each sample of the current swatch, so a wrong one can be spotted and taken again.

- Draw one place per sample from the start, in order, so nothing moves as samples land.
- Set the places in one strip of `surround` under the tag. Chips never sit on `sage`.
- Fill a place only with that sample's own color. An empty place is the empty chip, with its outline and dash.
- Put the sample's name, its marks and its “Re-take” button beside the chip, never on it.
- When every place is filled, “Save and continue” takes the trigger's position as the view's one primary button.

### Recents strip

Shows the swatches just saved, newest first.

- Add a swatch only after its reading is safely saved.
- Show the chip and code. Show marks under the code when any apply.
- Let the newest item appear in place with no slide. Movement at the edge of vision interrupts someone looking at the instrument.

### Simulated indicator

Says that readings are generated, for as long as the Demo Device is in use.

- Keep it visible in every session state. It has no close button.
- Use the hatch here and in the simulated mark, and nowhere else.
- Never show it in `caution`. It is a fact about the session, not a fault.

### Swatch table

Lists a collection, one swatch per row.

- Build it on the native macOS table so sorting, selection, resizing and VoiceOver work as people expect.
- Keep rows at `row` height. Set the code at weight 600 and everything else in `body`.
- Right-align numbers with tabular digits. L\*, C\* and h° take one decimal place, Spread takes two.
- Use `selection` for the selected row, never the system accent color.
- Leave a cell blank when there is no number. Never write 0.

### Collection sidebar

Lists the person's collections and how many swatches each holds.

- Build it on the native macOS sidebar, with `drawer` as an opaque background in place of the translucent material.
- Fill the selected collection with `on-drawer` and set its text in `drawer`.
- The focus ring here is `on-drawer`, because `ink` does not show on green.
- Never put color chips in the sidebar.

### Color chip

Shows one measured color on a neutral mat.

- Fill it with the item's current value, color-managed by macOS for the display it is on. Never use the stored sRGB number.
- Give every chip its `surround` mat. Put no text, icon, border, shadow or gradient on the color itself.
- When there is no value, drop the mat and show an outline with a dash. A plain blank square would read as a white swatch.
- Put marks beside or under the chip, never on it.
- Change color in one step. A fade would show colors nobody measured.

### Row state

Shows where a swatch stands in the queue.

- Use the same three shapes and words in capture and in the collection.
- An open ring is pending, a filled check is captured, a half ring is set aside.
- Draw the icon in `leaf` and the word in `ink`. The shape and the word carry the meaning, so the green is never the only signal.
- Keep the icon at 16 px. Anything larger puts a patch of green near the measured colors.

### Mark

Says what a color or a reading can't promise.

- Use all twelve shapes as drawn. Each is distinct without color, so a mark works in grayscale.
- Show the shape alone in a table row, and the shape with its label everywhere else.
- Draw marks in `ink`. A mark is information, not a warning, so it is never `caution` or `action`.
- Give each its VoiceOver name from the Collection Mode copy file.
- Show every mark that applies. Never merge two into one.

### Button

Starts an action.

- Use one primary button per view. It is `action`, the red of the tag's eyelet.
- Use `caution` only on the button that confirms a deletion or discards work.
- Take the label from the PRD copy files, word for word.
- Show the reason beside a disabled button when the person can do something about it.
- The focus ring is solid `ink`, 2px, with a 2px gap.
- `caution` is ochre so a delete button never looks like the scan button.

### Notice

Explains what happened and what to do next.

- Say what happened, then what to do, then what is safe. Take all three from the PRD copy files.
- Use the caution form only when scanning has failed or stopped. Everything else sits on `sage`.
- Place it beside the current swatch, inside the window. Never use a dialog for a failed scan: the next trigger press is the retry.
