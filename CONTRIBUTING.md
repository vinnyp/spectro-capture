# Contributing to SpectroCapture

Thanks for your interest. Please read this whole document before opening a PR — the project is at an early stage and the rules here reflect that.

## Where the project is

SpectroCapture is currently **design, not code**. The repository holds a product vision, product requirements, research briefs and the first accepted architecture decisions. No source code exists yet.

**Code contributions will open once the remaining architecture ADRs land** (see the [decision queue](docs/decisions/README.md#decision-queue)). Until then, the most useful way to contribute is to:
- Read [`docs/product/vision.md`](docs/product/vision.md) and the research in [`docs/briefs/`](docs/briefs)
- Open a GitHub Issue or Discussion if you spot a gap, a contradiction, or a question the research didn't answer
- Weigh in on open questions once they're posted for discussion (see [AGENTS.md](AGENTS.md) §3 for the current Decided / Recommended / Open list)

If you show up with a PR that adds source code before an architecture ADR exists for the area it touches, expect it to be redirected to a design discussion first, not merged.

## Ground rules

These apply to every contribution, code or otherwise. See [AGENTS.md](AGENTS.md) §4 for the full list; the ones most likely to bite a contributor:

- **Never commit vendor SDK binaries, headers, or license keys.** The instrument SDK is licensed by Nix, and this project may not distribute it. Only the separate live build uses it, with a copy you get from Nix under Nix's terms. Never share a live build.
- **No cloud features.** This is an offline-first, local-first app. A local SQLite file the user owns is the entire sync strategy — don't propose adding a server, an account system, or a sync service.
- **Product non-negotiables.** Corrections must never destroy prior data, and out-of-gamut colors must be marked honestly rather than silently substituted. These are product commitments, not implementation details up for debate.

## Workflow

1. Fork the repository (or branch directly if you have write access).
2. Create a branch for your change.
3. Open a PR against `main`. Keep it to **one logical change per PR** — don't bundle a docs fix with an unrelated proposal.
4. A maintainer reviews it. Expect discussion before merge, especially for anything touching scope or architecture.
5. Once approved, a maintainer merges it. Nobody pushes directly to `main`.

Once code exists: any PR that touches device-facing code should carry the `needs-hardware-verify` label. That label is **proposed, not yet created** — if you open the first such PR, create it.

## Testing without hardware

The architecture ([ADR-0005](docs/decisions/0005-module-layout-and-runtime.md)) puts all device access behind a `SpectroDevice` seam with a simulated Demo Device, specifically so contributors without a Nix Spectro 2 / Spectro L can build, run, and test the app. Once that seam exists:

- The Demo Device is the default for local development and CI. You should not need real hardware, or a Nix license key, to contribute to most of the app. Using a real instrument means making the live build yourself, with your own SDK copy and key from Nix. We have asked Nix to confirm that its terms allow this; read them before you start.
- If your change does touch a real-hardware code path, say so explicitly in the PR body, and describe what you verified on a real instrument (or flag that it still needs verification from someone who owns one).
- CI builds the published app, without the SDK. It cannot compile the instrument code or exercise any device code path. Human verification is the only check for that surface.

## Secret scanning

This is a public repo, and its one bespoke secret risk is the Nix Sensor vendor SDK license key (see [AGENTS.md](AGENTS.md) §5) — a format GitHub's partner-pattern scanning doesn't know about. Every commit is checked locally and in CI with [gitleaks](https://github.com/gitleaks/gitleaks) against `.gitleaks.toml`.

Setup, once per clone:

```
brew install gitleaks lefthook
lefthook install
```

`lefthook install` wires up a `pre-commit` hook that runs `gitleaks git --pre-commit --staged --redact --no-banner --config .gitleaks.toml` against your staged changes before each commit. CI runs the same config (`.github/workflows/gitleaks.yml`) against every push to `main` and every PR, so a bypassed or missing local hook still gets caught.

If the hook fires on a real key: remove it from the staged change before committing. Do not bypass the hook with `--no-verify`. If the key was ever committed (even locally, even if you amend it away), treat it as leaked and rotate it.

If the hook fires on a false positive: prefer a narrow, rule-scoped allowlist entry in `.gitleaks.toml` (under the specific rule's `[rules.allowlist]`, not a global allowlist) and explain why in the PR body. A `# gitleaks:allow` comment on the exact line is acceptable for a single provably-fake test fixture, but isn't a substitute for a proper allowlist entry when the pattern recurs.

## Decisions

Proposing an architecture change means writing an **ADR** (Architectural Decision Record) in `docs/decisions/`. Use the Nygard format, one file per decision:

```
docs/decisions/NNNN-title.md
```

with `Context`, `Decision`, and `Consequences` sections. A recommendation in a research brief's results is evidence for an ADR, not a substitute for one — don't cite "the research recommends X" as if it settled the question. See [AGENTS.md](AGENTS.md) §3 for what's currently Decided, Recommended, or Open.

## Commit & PR style

- Commit subject: imperative mood, 72 characters or fewer (`add CSV column mapping`, not `added` or `adds`).
- PR body: what changed, why, and how it was verified — including hardware verification if applicable.

## Code style

Not yet defined. SwiftFormat/SwiftLint configuration will land with the first code PR, once the architecture ADRs settle what the codebase looks like. Don't assume a style convention that isn't written down yet.

## Reporting issues

Use GitHub Issues. If your issue involves a license or SDK problem, describe the symptom — **do not paste your vendor license key** or any other credential into an issue, comment, or log excerpt.
