# M14 — Native Rust CTC emit (replace in-image ghost-story)

**Status:** **usable** — Slice 4 wires production Combine to in-process Rust `mms_emit` and drops Node `ghost-story serve` from the image/entrypoint.  
**Roadmap:** milestone **14** in [`docs/parity.md`](../parity.md).  
**Align ledger:** [`storyteller-align-parity.md`](storyteller-align-parity.md) (emit runtime was ghost-story; this milestone replaces that runtime).

## Goal

1. **Harness first** — freeze what `@storyteller-platform/ghost-story` actually produces
   (STEM bytes + HTTP job contract) so a Rust rewrite cannot silently drop format,
   model, or protocol behavior.
2. **Parity-preserving emit** — Rust MMS/CTC STEM emit that matches golden STEM
   (header contract + f16 frame tolerance), then swap production to in-process Rust.
   Keep one compose/image; optional GPU (CUDA / WebGPU-ROCm) as today.
3. Production Combine uses Rust once protocol + quality match (this milestone).

## What ghost-story produced (inventory; historical)

| Surface | Contract |
| --- | --- |
| Package | `@storyteller-platform/ghost-story@^0.3.4` (removed from image in slice 4) |
| Process | was `ghost-story serve` on loopback `:8765` |
| Capabilities | `GET /v1/capabilities` → `{protocol:1, services.emissions.{device,devices}}` |
| Devices | `cpu` / `cuda` / `webgpu` (+ others in upstream constants; Shelf tags map cuda→cuda, rocm→webgpu) |
| Files | `HEAD/PUT/GET /v1/files/{sha256}` (+ optional `?ext=.mp3`) |
| Jobs | `POST /v1/emissions/jobs` `{file, model?, language?, dtype?, range?}` → poll `?wait&revision` → `result.emissions.sha256` |
| Models | MMS ONNX under `/data/ghost-story/models` (~1.2GB); entrypoint now curls HF when empty |
| Default family | `mms` (char vocab, `tokenizer=none`); quartznet/citrinet variants exist upstream |
| STEM | Magic `STEM`, **v3**, dense float16 when `vocab≤128`, sparse top-K=16 when larger; MMS Lamp fixture is dense 31-class |
| Job `run` meta | `variant`, `dtype`, `device`, `batchSize`, `chunkSeconds`, `startOffsetSeconds`, `endOffsetSeconds` (also in STEM header) |

Shelf: HTTP client kept behind `SHELF_CTC_EMIT_BACKEND=http` (legacy/debug); STEM decode (`stem.rs`); forced-align + Combine pipeline; **production emit = `mms_emit`**.

## Current todo (ordered slices)

| # | Slice | Acceptance |
| --- | --- | --- |
| 1 | **Ghost-story STEM harness** | **Done** — golden `Lamp_and_Rain.stem` + emit JSON; Rust decode locks header/vocab/frames; `scripts/capture_ctc_stem_fixture.py` |
| 2 | **Protocol / feature parity checklist** | **Done** — checklist below inventoried against ghost-story 0.3.4 (unchecked items = still owed / deferred) |
| 3 | **Rust CTC emit (MMS)** | **Done** — `mms_emit.rs` + `encode_dense_stem_v3`; Lamp golden max-abs ≤ 0.04 (ORT vs transformers.js) |
| 4 | **Wire + drop Node** | **Done** — image/entrypoint uses Rust emit; Node ghost-story removed; model cache path kept; Four Lamps gate on CI |

## Parity checklist (must not lose)

Checked = locked by harness or existing Shelf code. Unchecked = deferred leftovers (not Slice 4 blockers).

### STEM format
- [x] Magic `STEM`, versions 1/2/3 decode (emit **v3**) — decode + Lamp golden
- [x] Dense f16 rows (`vocab ≤ 128`) — Lamp golden is dense 31-class; sparse top-K=16 path exists in decode, no sparse golden yet
- [x] Header timings: `seconds_per_frame`, start/end offsets — asserted vs `Lamp_and_Rain.emit.json`
- [x] Char tokenizer (`tokenizer_kind=0`); reject unigram for align (already in Shelf)
- [x] Vocab map token→index; blank index; classes == vocab size — golden + `stem_header_matches_mms_golden`

### Emit behavior
- [x] Default model family `mms` (fp32 on CPU) — `mms_emit` + Lamp golden
- [ ] Optional `language` / `dtype` / audio `range` on job body (HTTP client still sends; Rust path ignores)
- [x] Multi-file book emit: same vocab/blank/spf across files (`emit_book`)
- [x] STEM cache reuse by `{audio}.stem` / sole `*.stem` in work dir
- [ ] Devices: cpu; cuda; webgpu (AMD `:rocm` tag path) — CPU path production; GPU EP wiring deferred

### HTTP / ops (legacy)
- [x] Bearer API key; capabilities probe — kept for `SHELF_CTC_EMIT_BACKEND=http` only
- [x] Upload-by-sha; long-poll job with revision; download emissions by sha — client already
- [x] Soft retry when poll connection drops (OOM restart) — client already
- [x] Model install / cache under `/data/ghost-story` — entrypoint curls HF ONNX + vocab when empty

### Quality gates
- [x] Golden STEM fixture decode + compare helper (`emissions_max_abs_diff`) — this harness
- [x] `four-lamps-combine` gate after swap (CI)
- [ ] Optional RotK / private battery — not required to close M14; overnight Measure

## Out of milestone
- Replacing forced-align / exclusions / SMIL (already Rust)
- Whisper production path
- Reintroducing a ghost-story **sidecar** compose
- Inventing a new emissions file format

## Acceptance (milestone-level)
- [x] Harness goldens + capture script in-tree; CI runs decode locks without GPU
- [x] Rust emit matches golden STEM contract for Lamp_and_Rain (header + frames; f16 tol)
- [x] Production image can run Combine without Node ghost-story serve
- [x] Four Lamps gate green; parity.md marks M14 usable
