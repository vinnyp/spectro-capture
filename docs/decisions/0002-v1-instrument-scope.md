# ADR-0002: v1 instrument scope — Nix Spectro 2 and Spectro L

**Status:** Proposed
**Date:** 2026-12-29
**Evidence:** [SDK audit](../briefs/nix-universal-sdk-audit-findings.md) (vendor documentation, not yet observed on hardware); the [SDK's published EULA](https://github.com/nixsensor/nix-universal-sdk-ios-dist) (read 2026-12-29); [X-Rite and prior-art findings](../briefs/xrite-sdk-and-oss-prior-art-findings.md) (web research). Every licensing reading here is a lay reading, not legal advice.

## Context

The [vision](../product/vision.md) already limits v1 to one instrument family and cites this ADR for it. Six locked PRDs build on that limit. This record states the limit, its reasons, and what would reopen it.

- **The Nix Spectro 2 and Spectro L are the two Nix instruments that return spectra.** The Mini, Pro and QC lines return color values only, and the product's stored value is a spectrum.
- **The Nix SDK is easy to build against, but the right to ship it is not established.** It is a public package with published documentation, so the repo can depend on it without containing it. The EULA published with it is a free-trial license, though. It limits use to the customer's internal business purposes, bars distributing the software, bars combining it with an "unapproved third party product", bars using it to build products "competitive to Nix Sensor", bars publicizing its results without written consent, and can be revoked at any time (§3.1, §3.2(c), §3.3(b), §7.1). A purchased subscription falls under a separate agreement (§4.2), whose terms the project has not recorded. The earlier briefs did not analyze this.
- **X-Rite's own SDK is harder to reach.** Access is by request, and its fees, NDA and redistribution terms are not published.
- **ArgyllCMS reaches about 30 other instruments, but by a different integration:** a separate AGPL-3.0 program run as a subprocess. Supporting it in v1 would double the device layer, on hardware the project does not own.

## Decision

1. The core team builds and verifies v1 for the **Nix Spectro 2 and Spectro L only**, through the vendor's Swift SDK, over Bluetooth and USB.
2. Other Nix instruments are not offered as connectable, even though the SDK can discover them.
3. The project does not pursue the X-Rite OEM SDK.
4. All device access goes through the `SpectroDevice` seam ([ADR-0005](0005-module-layout-and-runtime.md)). Nothing above the seam may use an SDK type or contain Nix-specific device-control logic. Stored device facts, user-facing copy and the Nix Toolkit CSV import may name Nix.
5. A community contributor may add an instrument behind the seam at any time. It merges when someone who owns that instrument has verified it.
6. An ArgyllCMS adapter is the leading v2 candidate. It needs its own ADR, which must settle the AGPL boundary.
7. **Written terms from Nix are a gate.** Until the project holds written permission or an agreement that covers it, no build containing the SDK is distributed to anyone, and no results obtained with the SDK are published. That covers hardware-spike results and the conformance results that Device R6.21 has contributors attach to public PRs. The terms need to cover building against the SDK at all, given the "unapproved third party product" wording, shipping the SDK inside a free, open-source app, whether the app counts as competitive, which license key end users supply, and publishing test results. Work against the Demo Device does not wait on this.

The Demo Device and readings imported from a Nix Toolkit export are not instruments under this decision. The PRDs own both.

## Consequences

**Positive.** One SDK, one licensing model and one calibration flow to build and verify. The seam keeps later instruments from reaching into the core.

**Negative.** v1 depends on one vendor's SDK, license service and terms. If Nix withdrew any of them, live capture would stop working for users once their authorization lapsed. Their files, the Demo Device, browsing and export would keep working.

**Verification.** A claim that v1 supports a model needs the hardware conformance run on that model. The owner has a Spectro 2 and no Spectro L, so v1 is verified on the **Spectro 2**. The Spectro L stays unverified until someone who owns one runs the suite and shares the results, under the terms in Decision 7. Whether an unverified Spectro L can connect with a notice or is held back is the owner's call before release.

**What would reopen this.** Nix declines the terms in Decision 7, or later changes its SDK or terms in a way an open-source app cannot meet; the hardware spike finds the SDK cannot supply spectra or raw payloads as documented; or the owner decides to bring a second instrument family into v1.
