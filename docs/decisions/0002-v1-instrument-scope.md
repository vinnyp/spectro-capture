# ADR-0002: v1 instrument scope — Nix Spectro 2 and Spectro L

**Status:** Accepted — ratified 2026-12-29 by the project owner. Amended the same day: nothing the project publishes contains the Nix SDK (Decisions 7 and 8).
**Date:** 2026-12-29
**Evidence:** [SDK audit](../briefs/nix-universal-sdk-audit-findings.md) (vendor documentation, not yet observed on hardware); the [Nix SDK evaluation EULA](https://www.nixsensor.com/wp-content/uploads/2025/02/NIX-SDK-EULA-READ-BEFORE-USE-Demo.pdf) (last updated 2025-01-28, read 2026-12-29); [X-Rite and prior-art findings](../briefs/xrite-sdk-and-oss-prior-art-findings.md) (web research). Every licensing reading here is a lay reading, not legal advice.

## Context

The [vision](../product/vision.md) already limits v1 to one instrument family and cites this ADR for it. Six locked PRDs build on that limit. This record states the limit, its reasons, and what would reopen it.

- **The Nix Spectro 2 and Spectro L are the two Nix instruments that return spectra.** The Mini, Pro and QC lines return color values only, and the product's stored value is a spectrum.
- **The Nix SDK can be used without being included in the repo, but not redistributed.** The only license the project has is Nix's evaluation EULA. It bars distributing the SDK or placing it on a public network (§3.2(c)(i), (v)), publicizing results without written consent (§3.3(b)), and using the SDK to build products "competitive to Nix Sensor" (§3.2(c)(iv)). It also bars combining the SDK with an "unapproved third party product" (§3.2(c)(ii)), so whether other people may build this app with their own copy is not settled. Nix can end the license at any time without notice (§7.1(b)). The owner has written to Nix.
- **X-Rite's own SDK is harder to reach.** Access is by request, and its fees, NDA and redistribution terms are not published.
- **ArgyllCMS reaches about 30 other instruments, but by a different integration:** a separate AGPL-3.0 program run as a subprocess. Supporting it in v1 would double the device layer, on hardware the project does not own.

## Decision

1. The core team builds and verifies v1 for the **Nix Spectro 2 and Spectro L only**, through the vendor's Swift SDK, over Bluetooth and USB.
2. Other Nix instruments are not offered as connectable, even though the SDK can discover them.
3. The project does not pursue the X-Rite OEM SDK.
4. All device access goes through the `SpectroDevice` seam ([ADR-0005](0005-module-layout-and-runtime.md)). Nothing above the seam may use an SDK type or contain Nix-specific device-control logic. Stored device facts, user-facing copy and the Nix Toolkit CSV import may name Nix.
5. A community contributor may add an instrument behind the seam at any time. It merges when someone who owns that instrument has verified it.
6. An ArgyllCMS adapter is the leading v2 candidate. It needs its own ADR, which must settle the AGPL boundary.
7. **Nothing the project publishes contains the Nix SDK or a license key** (owner decision, 2026-12-29). That covers the repo, CI artifacts and the released app.
   - The **published app** has the Demo Device, import, browsing and export. It cannot connect to a real instrument.
   - The **live build** adds the instrument. A person makes it on their own Mac, with an SDK copy and key they got from Nix under Nix's terms. They may not pass that build on.
8. **No results obtained with the SDK are published until Nix consents in writing.** That covers hardware-spike results and conformance results. Until then, a PR that needs hardware verification says only that it was done, and by whom.

The Demo Device and readings imported from a Nix Toolkit export are not instruments under this decision. The PRDs own both.

## Consequences

**Positive.** One SDK, one licensing model and one calibration flow to build and verify. The seam keeps later instruments from reaching into the core.

**Negative.** The download cannot scan with a real instrument. A Cataloger who wants to scan has to build the app from source, get the SDK and get a key, which most of them will not do. Until Nix agrees to distribution, v1's main use is open only to people who can build a Mac app. The locked PRDs assume the released app connects to an instrument, and the [post-lock list](../product/post-lock.md) tracks what they need. v1 also depends on one vendor's SDK, license service and terms. If Nix withdrew any of them, live capture would stop working for users once their authorization lapsed. Their files, the Demo Device, browsing and export would keep working.

**Verification.** A claim that v1 supports a model needs the hardware conformance run on that model. The owner has a Spectro 2 and no Spectro L, so v1 is verified on the **Spectro 2**. The Spectro L stays unverified until someone who owns one runs the suite and, once Decision 8 allows it, shares the results. Whether an unverified Spectro L can connect with a notice or is held back is the owner's call before release.

**What would reopen this.** Nix gives written permission to distribute the SDK in the app, which would allow one download that scans; Nix objects to people building the app with their own SDK copy, or changes its SDK or terms in a way an open-source app cannot meet; the hardware spike finds the SDK cannot supply spectra or raw payloads as documented; or the owner decides to bring a second instrument family into v1.
