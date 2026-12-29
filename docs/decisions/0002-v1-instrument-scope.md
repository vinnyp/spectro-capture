# ADR-0002: v1 instrument scope — Nix Spectro 2 and Spectro L

**Status:** Accepted — ratified 2026-12-29 by the project owner.
**Date:** 2026-12-29
**Evidence:** [SDK audit](../briefs/nix-universal-sdk-audit-findings.md) (vendor documentation, not yet observed on hardware); the [SDK's published license](https://github.com/nixsensor/nix-universal-sdk-ios-dist) (read 2026-12-29); [X-Rite and prior-art findings](../briefs/xrite-sdk-and-oss-prior-art-findings.md) (web research). Every licensing reading here is a lay reading, not legal advice.

## Context

The [vision](../product/vision.md) already limits v1 to one instrument family and cites this ADR for it. Six locked PRDs build on that limit. This record states the limit, its reasons, and what would reopen it.

- **The Nix Spectro 2 and Spectro L are the two Nix instruments that return spectra.** The Mini, Pro and QC lines return color values only, and the product's stored value is a spectrum.
- **The Nix SDK can be built against without being included in the repo.** It is a public package with published documentation. The license published with it is a restrictive trial license, so the project does not rely on it: the owner holds a separate agreement with Nix and has confirmed that the project may proceed (2026-12-29).
- **X-Rite's own SDK is harder to reach.** Access is by request, and its fees, NDA and redistribution terms are not published.
- **ArgyllCMS reaches about 30 other instruments, but by a different integration:** a separate AGPL-3.0 program run as a subprocess. Supporting it in v1 would double the device layer, on hardware the project does not own.

## Decision

1. The core team builds and verifies v1 for the **Nix Spectro 2 and Spectro L only**, through the vendor's Swift SDK, over Bluetooth and USB.
2. Other Nix instruments are not offered as connectable, even though the SDK can discover them.
3. The project does not pursue the X-Rite OEM SDK.
4. All device access goes through the `SpectroDevice` seam ([ADR-0005](0005-module-layout-and-runtime.md)). Nothing above the seam may use an SDK type or contain Nix-specific device-control logic. Stored device facts, user-facing copy and the Nix Toolkit CSV import may name Nix.
5. A community contributor may add an instrument behind the seam at any time. It merges when someone who owns that instrument has verified it.
6. An ArgyllCMS adapter is the leading v2 candidate. It needs its own ADR, which must settle the AGPL boundary.
7. **Everyone brings their own Nix license key.** No key is embedded in the source, the build or the released app. Anyone who downloads the app, or builds it, gets their own key from Nix to use a real instrument. The Demo Device needs no key (Device R6.2, R6.3).

The Demo Device and readings imported from a Nix Toolkit export are not instruments under this decision. The PRDs own both.

## Consequences

**Positive.** One SDK, one licensing model and one calibration flow to build and verify. The seam keeps later instruments from reaching into the core.

**Negative.** Each user needs their own key before their first real scan, which is a setup step the app has to guide them through (Device §2). v1 also depends on one vendor's SDK, license service and terms. If Nix withdrew any of them, live capture would stop working for users once their authorization lapsed. Their files, the Demo Device, browsing and export would keep working.

**Verification.** A claim that v1 supports a model needs the hardware conformance run on that model. The owner has a Spectro 2 and no Spectro L, so v1 is verified on the **Spectro 2**. The Spectro L stays unverified until someone who owns one runs the suite and shares the results. Whether an unverified Spectro L can connect with a notice or is held back is the owner's call before release.

**What would reopen this.** Nix changes its SDK or terms in a way an open-source app cannot meet; the hardware spike finds the SDK cannot supply spectra or raw payloads as documented; or the owner decides to bring a second instrument family into v1.
