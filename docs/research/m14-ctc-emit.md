# M14 — Native Rust CTC emit (replace in-image ghost-story)

**Status:** **partial** — Slice 3 Rust MMS CTC STEM emit lands (ORT; Lamp golden within f16 tol); production Combine still ghost-story until slice 4.  
**Roadmap:** milestone **14** in [`docs/parity.md`](../parity.md).  
**Align ledger:** [`storyteller-align-parity.md`](storyteller-align-parity.md) (emit runtime done via ghost-story; this milestone replaces that runtime).

## Goal

1. **Harness first** — freeze what `@storyteller-platform/ghost-story` actually produces
   (STEM bytes + HTTP job contract) so a Rust rewrite cannot silently drop format,
   model, or protocol behavior.
2. **Parity-preserving emit** — Rust MMS/CTC STEM emit that matches golden STEM
   (header contract + f16 frame tolerance), then swap the in-image Node runtime
   behind the same `CtcEmitClient` / loopback URL (or in-process). Keep one
   compose/image; optional GPU (CUDA / WebGPU-ROCm) as today.
3. Production Combine stays on ghost-story until Rust matches protocol + quality.

## What ghost-story produces (inventory)

| Surface | Contract |
| --- | --- |
| Package | `@storyteller-platform/ghost-story@^0.3.4` in `deploy/Dockerfile` |
| Process | `ghost-story serve` on loopback `:8765` (`deploy/entrypoint.sh`) |
| Capabilities | `GET /v1/capabilities` → `{protocol:1, services.emissions.{device,devices}}` |
| Devices | `cpu` / `cuda` / `webgpu` (+ others in upstream constants; Shelf tags map cuda→cuda, rocm→webgpu) |
| Files | `HEAD/PUT/GET /v1/files/{sha256}` (+ optional `?ext=.mp3`) |
| Jobs | `POST /v1/emissions/jobs` `{file, model?, language?, dtype?, range?}` → poll `?wait&revision` → `result.emissions.sha256` |
| Models | `ghost-story install ctc-model` → MMS ONNX under `/data/ghost-story/models` (~1.2GB) |
| Default family | `mms` (char vocab, `tokenizer=none`); quartznet/citrinet variants exist upstream |
| STEM | Magic `STEM`, **v3**, dense float16 when `vocab≤128`, sparse top-K=16 when larger; MMS Lamp fixture is dense 31-class |
| Job `run` meta | `variant`, `dtype`, `device`, `batchSize`, `chunkSeconds`, `startOffsetSeconds`, `endOffsetSeconds` (also in STEM header) |

Shelf already: HTTP client (`ctc_emit.rs`), STEM decode (`stem.rs`), forced-align + Combine pipeline. **Gap = emit only.**

## Current todo (ordered slices)

| # | Slice | Acceptance |
| --- | --- | --- |
| 1 | **Ghost-story STEM harness** | **Done** — golden `Lamp_and_Rain.stem` + emit JSON; Rust decode locks header/vocab/frames; `scripts/capture_ctc_stem_fixture.py` |
| 2 | **Protocol / feature parity checklist** | **Done** — checklist below inventoried against ghost-story 0.3.4 (unchecked items = still owed by Rust emit) |
| 3 | **Rust CTC emit (MMS)** | **Done** — `mms_emit.rs` + `encode_dense_stem_v3`; Lamp golden max-abs ≤ 0.04 (ORT vs transformers.js) |
| 4 | **Wire + drop Node** | Image/entrypoint uses Rust emit; ghost-story npm optional/removed; Four Lamps gate still green |

## Parity checklist (must not lose)

Checked = locked by harness or existing Shelf code. Unchecked = still owed by Rust emit / swap.

### STEM format
- [x] Magic `STEM`, versions 1/2/3 decode (emit **v3**) — decode + Lamp golden
- [x] Dense f16 rows (`vocab ≤ 128`) — Lamp golden is dense 31-class; sparse top-K=16 path exists in decode, no sparse golden yet
- [x] Header timings: `seconds_per_frame`, start/end offsets — asserted vs `Lamp_and_Rain.emit.json`
- [x] Char tokenizer (`tokenizer_kind=0`); reject unigram for align (already in Shelf)
- [x] Vocab map token→index; blank index; classes == vocab size — golden + `stem_header_matches_mms_golden`

### Emit behavior
- [x] Default model family `mms` (fp32 on CPU) — `mms_emit` + Lamp golden
- [ ] Optional `language` / `dtype` / audio `range` on job body (client already sends)
- [ ] Multi-file book emit: same vocab/blank/spf across files (`emit_book`)
- [ ] STEM cache reuse by `{audio}.stem` / sole `*.stem` in work dir
- [ ] Devices: cpu; cuda; webgpu (AMD `:rocm` tag path)

### HTTP / ops (until in-process)
- [x] Bearer API key; capabilities probe before ready — `ctc_emit.rs` + entrypoint (keep until in-process)
- [x] Upload-by-sha; long-poll job with revision; download emissions by sha — client already
- [x] Soft retry when poll connection drops (OOM restart) — client already
- [ ] Model install / cache under `/data/ghost-story` — or Rust-side ONNX cache equivalent

### Quality gates
- [x] Golden STEM fixture decode + compare helper (`emissions_max_abs_diff`) — this harness
- [ ] `four-lamps-combine` still PASS after swap
- [ ] Optional RotK / private battery — not required to start; overnight Measure

## Out of milestone
- Replacing forced-align / exclusions / SMIL (already Rust)
- Whisper production path
- Reintroducing a ghost-story **sidecar** compose
- Inventing a new emissions file format

## Acceptance (milestone-level)
- [x] Harness goldens + capture script in-tree; CI runs decode locks without GPU
- [x] Rust emit matches golden STEM contract for Lamp_and_Rain (header + frames; f16 tol)
- [ ] Production image can run Combine without Node ghost-story serve
- [ ] Four Lamps gate green; parity.md marks M14 usable
