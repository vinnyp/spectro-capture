# SpectroCapture

Digitize a whole physical color collection as fast as you can scan it.

SpectroCapture is an open-source macOS app for **bulk color acquisition**. If you own a spectrophotometer and a collection of markers, swatches, paints, or other physical color samples, it lets you import an inventory and then scan heads-down through it — no metadata entry between scans — until the whole collection lands in a local database that's yours: portable, queryable, and never locked to a vendor account.

It is not verification software. Every existing desktop app for this hardware class exists to answer "does this sample match the standard?", one scan at a time. SpectroCapture answers a different question: can I get my whole collection scanned in efficiently? It's built for collectors, creatives, and makers who want their colors as data, not for a print-QC pressroom, and it's meant to be the only open-source option in an ecosystem where the open, instrument-agnostic color tools people already trust can't talk to this hardware at all.

What it isn't, on purpose:
- Not a color-matching tool — no PANTONE, RAL, or NCS library lookup.
- Not a cloud product — no account, no server, no sync service. The SQLite file you get back *is* the sync strategy.
- Not a way to hide reality — colors that fall outside standard sRGB are marked as such, not silently rendered as the "closest" color.

## Why this exists

If you search for software that talks to a consumer spectrophotometer, what you'll find — Nix Print Pro, SpotOn Spec, MeasureColor, and the RIP/tinting tools around them — is all built the same way: measure one sample, compare it to a standard, report the delta. That's the right tool if you're checking a print against a reference. It's the wrong shape if you're trying to get a 200-item collection into a database, one scan at a time, stopping to enter metadata between every item. Nobody — first-party, partner, or open source — builds for inventory-first bulk capture. That gap is what SpectroCapture is for.

## Status

The first working slice uses the Demo Device on a temporary capture screen. It opens a local SQLite file, scans invented swatches, shows saved readings and resumes an unfinished collection after relaunch. CSV import, real instruments, export and the final capture layout are not built yet. Development files are for sample data; real collections wait for the storage gate in the engineering plan.

To run the Debug app, use Apple silicon, macOS 15 or later and full Xcode 27:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
scripts/build-core shipping
open apple/SpectroCapture.xcodeproj
```

Select the SpectroCapture scheme and Debug configuration, then run. Choose where to keep the file, pick Demo Device, and choose Debug → Load sample list (developer). Start capture and scan the twelve invented swatches. Return scans while the capture area has focus; the Scan button works too. Each swatch takes three samples. Quit and reopen to resume. Loading the sample list again is refused because the collection already exists. Release builds exclude the sample list and begin with the empty collection wording.

Read the docs before assuming anything about how this will be built:
- [`docs/product/vision.md`](docs/product/vision.md) — what this is, who it's for, scope
- [`docs/briefs/`](docs/briefs) — the research behind the architecture decisions still to come

## How it will work

- **Import your inventory.** Bring a CSV of what you're digitizing — one row per item, mapped to whatever identifier and metadata columns you already track. This is the wedge: get the list in before you pick up the instrument.
- **Scan heads-down.** Connect your instrument and work through the queue, one item after another, without stopping to type anything in between scans. The pace is set by how fast your instrument can take a reading, not by the software.
- **Browse and query your own data.** Everything — the raw instrument payload and the derived color spaces — lands in a local SQLite file you own. Export to CSV, or query the file directly with any SQLite client. Nothing about your collection lives anywhere else.

## Hardware

v1 targets the **Nix Spectro 2 / Spectro L** (Nix Sensor), over BLE or USB. Nix's license does not let this project distribute its SDK, so the app we publish will not connect to an instrument. It will run against a simulated Demo Device, and import, browse and export collections. To scan with a real instrument you will have to build the app yourself, with your own SDK copy and license key from Nix. We have contacted Nix about this. The SDK is architecturally single-device and single-session: one instrument, one scan in flight, at a time, so that's what v1 supports.

## Contributing

Contributions go through a branch, review and an attended merge. See [CONTRIBUTING.md](CONTRIBUTING.md) for the current stage and how to get involved before then.

## License

[MIT](LICENSE), except the CIE color tables in [`core/spectro-color/data/`](core/spectro-color/data/README.md), which are © International Commission on Illumination (CIE) under CC BY-SA 4.0.
