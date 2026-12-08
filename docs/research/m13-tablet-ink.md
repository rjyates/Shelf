# M13 — Post-M8 drawing: generic tablet ink → golden OEM backends

**Status:** **usable** on `feat/m13-tablet-ink` (G1 `surface` + G2 Nomad golden #1).  
**Roadmap:** milestone **13** in [`docs/parity.md`](../parity.md).  
**Ledger / do-not-retread:** [`nomad-stylus.md`](nomad-stylus.md).

## Goal

1. **G1** — One portable mid-stroke path (`InkHostView` Surface) that works on any
   stylus Android tablet **without** OEM refresh APIs, behind the same
   `EinkRefresh` contract as Nomad.
2. **G2** — Deepen devices we can physically smoke. Nomad (`ratta_pw` +
   SPEED/A2 + tip lead) is golden #1. Further OEMs (e.g. Onyx `EpdController`)
   only with hardware in hand — never from datasheets alone.

## Backend ids

| Id | Who | Mid-stroke | OEM knobs |
| --- | --- | --- | --- |
| `ratta_pw` | SuperNote Nomad / Ratta e-ink service or `hteink`/`eink` feature | `InkHostView` | SPEED screen mode + host A2 + tip lead + soft DU on exit |
| `surface` | Other stylus Android tablets | `InkHostView` | none |
| `noop` | No stylus / non-Android / attach failure | Flutter `InkOverlay` Canvas | none |

Flutter skips Canvas only when `hostLive` (attach succeeded), never on probe
alone. See `inkNativeOwnsPen`.

## Current todo (ordered slices)

| # | Slice | Acceptance |
| --- | --- | --- |
| 1 | **G1 Surface backend** | **Done** — `surface` vs `ratta_pw` probe; OEM SPEED/A2/tip lead gated; Dart re-probe; fly-path + parity Partial |
| 2 | **G1 regression tests** | **Done** — surface/re-probe/ownership tests + skill note |
| 3 | **G2 Nomad golden** | **Done** — diagnose `oem_refresh`/`golden=nomad`; ledger marks Nomad G2#1; no invented Onyx |
| 4 | **Close M13 docs** | **Done** — parity usable; G1/G2 ledger closed for Nomad; further OEMs parked |

## Out of milestone

- Notes HandWrite / PWCore / `librecgnition` / raw `/dev/ebc` as primary path
  (ebc stays opt-in experiment).
- Onyx or other OEM backends without a physical smoke device.
- Azimuth calligraphy (O10), ink marks UI (O11), per-vendor settings (O13).
- M18 notebook UI / M19 vocabulary UI.

## Acceptance (milestone-level)

- [x] Non-Ratta stylus Android selects `surface` and can attach live ink host
- [x] Nomad still selects `ratta_pw` with SPEED+A2+tip lead
- [x] Flutter Canvas remains fallback when probe is `noop` or attach fails
- [x] Tests lock the Dart seams CI can see; device EMR smoke stays manual
- [x] Docs: this file + parity + nomad-stylus agree on G1/G2 status
