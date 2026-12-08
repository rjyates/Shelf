# SuperNote Nomad stylus & live ink (Shelf)

Device used for all physical smoke: `SN078F10019410` · Supernote Nomad · Android 11 /
SDK 30 · build `eng.supern.20261019.184438`. Evidence: REA + `adb` / `getevent`.

**Scope today (M13 G1):** Nomad keeps OEM SPEED+A2 (`ratta_pw`). Other stylus
Android tablets use the same `InkHostView` Surface without OEM knobs
(`surface`). No stylus / attach failure → Flutter Canvas (`noop`). Physical
OEM smoke remains Nomad-only (`SN078F10019410`). Fly path:
[`m13-tablet-ink.md`](m13-tablet-ink.md).

**Shipped Nomad path (2026-11-04, ~0.15–0.2s tip lag):** translucent
`InkHostView` + `ShelfEink` SPEED screen mode + A2 host update mode + tip lead.
Code: `EinkRefreshPlugin.kt`, `InkHostView.kt`, `ShelfEink.kt`, `eink_refresh.dart`.
Commit family: `feat/nomad-ink-latency` / “lock Shelf Nomad ink overlay…”.
Mid-stroke “fill-in while drawing” experiments abandoned (see Do not retread).

Read **Do not retread** before changing ink. Older sections are historical.

### Roadmap (drawing) — parity **milestone 13**

1. **G1 Generic Android tablet drawing** — **shipped** as backend `surface`:
   same `InkHostView` mid-stroke path without OEM refresh APIs. Nomad keeps
   SPEED+A2 behind `ratta_pw` on the same `EinkRefresh` contract.
2. **G2 Golden tablets** — **Nomad = golden #1** (`diagnose.golden=nomad`,
   `oem_refresh=true`). Further devices (e.g. Onyx `EpdController`) only when
   we can smoke them the way we did Nomad. Do not invent backends from
   datasheets alone. Fly path: [`m13-tablet-ink.md`](m13-tablet-ink.md).

---

## Current product behavior

1. Probe (priority order):
   - Ratta `getSystemService("eink")` or features `android.software.eink` /
     `hteink` → `ratta_pw` (Shelf overlay + OEM; not Notes PWCore).
   - Stylus `InputDevice` / handwriting feature → `surface` (host, no OEM).
   - Else → `noop` (Flutter Canvas).
2. Ink mode on (`surface` or `ratta_pw`): attach translucent `InkHostView` on
   activity `android.R.id.content` over the reader content rect; harden WebView
   `user-select`; consume stylus in `MainActivity` only when host ready (fingers
   still page-turn). **`ratta_pw` only:** `EinkManager.setScreenMode(SPEED=2)` +
   host A2.
3. Mid-stroke: draw into a **transparent** host bitmap → one coalesced
   `lockCanvas`/`present` per MotionEvent; tip lead (~28 ms / max 14 px) on
   `ratta_pw` only.
4. Pen-up: emit stroke on `shelf.eink/strokes` for persistence; **no** soft refresh.
5. Ink mode off: remove host; Flutter paints committed strokes. **`ratta_pw`
   only:** restore screen mode + soft DU once. Live A2 looks thinner until exit
   — accepted.

`noop`: Flutter `InkOverlay` global pointer route + Canvas (no native host).

### Portability (honest)

| Piece | Scope today |
| --- | --- |
| Flutter `InkOverlay` + stroke math (`ink_pipeline`) | Fallback when `noop` or attach fails |
| Probe → `ratta_pw` + SPEED/A2 + tip lead | **Nomad / Ratta only** (proven golden) |
| Probe → `surface` (`InkHostView`, no OEM) | **G1** — stylus Android without Ratta features |

Ratta (`hteink` / `eink` service) always wins over `surface`. Non-Ratta e-ink
without a stylus InputDevice stays `noop` until a golden backend ships for that
device (G2 — hardware + smoke required).

### What Notes / Atelier do (and what InkFlow does instead)

Notes tip feel is `librecgnition.so` `ThreadUpdateEpdc` → `HTEINK_IOC_DISPAREA` on
`/dev/ebc` (direct overlay FB), plus HandWrite / SF STARTPW / PWCore. Atelier is
the same first-party HandWrite lane with drawing tools — that is why it matches
Notes speed. InkFlow is different: USB graphics-tablet → PC LCD, not on-panel
wet ink. Shipping Notes `.so` / PWCore remains out of product scope.

**Update 2026-11-16:** open clean-room clients (inkRead / plateaukao) show a
sideloaded app can *claim* the HandWrite binder (`service_myservice`) and let
**firmware** paint wet ink — the app must not treat HandWrite as a pixel feed
for its own Surface. That is a different strategy from the SPEED+A2 host below.
Investigation: `docs/research/nomad-atelier-inkflow.md`. Spike before productizing.

---

## Do not retread (hard-won)

| Do not | Why | Symptom we saw |
| --- | --- | --- |
| Mid-stroke `EinkManager.screenRefresh` | Queues panel GC | ~0.5s+ tip lag |
| Soft refresh on every pen-up (sync) | Fights SPEED/A2 | Sticky tip, worse feel |
| Mid-stroke fill-in (DU host, no SPEED, polish-after-lift, view-mode flip) | Fought tip feel or looked unchanged / worse | Abandoned 2026-11-04; keep SPEED+A2 |
| `enableFullUiAuto(false)` without working EMR | Freezes UI partials | Ink invisible until mode exit |
| Notes HandWrite binder as *pixel source for our Surface* | Reply `realTimeHandWriting` ≠ our pixels | No mid-stroke ink (still true). Firmware-paints-overlay claim path is separate — see `nomad-atelier-inkflow.md` |
| `PWCoreCtrl` / SF Communicate from sideload | SecurityException / no paint | Dead end |
| FastPW `postRectForPw` + host bmp chase | Plateau ~0.5s; easy to blank page | White page / flash |
| `SYNC_PW` mid-stroke | Bad waveform for our host | Flash + white page |
| Seed WebView / PixelCopy into host bmp | Opaque page cover | White page when drawing |
| PixelCopy Flutter SurfaceView | Unsafe | SIGBUS |
| `deinitForPw` on exit | Firmware bug | Scudo abort |
| Present every history sample | UI thread flood | ANR, 8–21s/event |
| Live `initForPw`+refresh from `diagnose`/`ensureReady` | Hot path | SIGSEGV with reader open |
| Mid-stroke Flutter Canvas on Nomad accelerated | Panel ignores Flutter damage | Ink only after mode exit |
| `setState` on every native stroke while ink mode on | Flutter invalidate | Full GC flash |
| Reload stroke geometry from server after save | EMA/finalize morph | Path changes after lift |
| Cover EMR (if ever) with opaque Surface | Z-order | Overlay invisible |
| Attach `InkHostView` as FlutterView sibling + `setZOrderMediaOverlay` only | After Readium PlatformView, host Surface sits under the reader | Pen consumed, no visible marks |
| Gate Flutter capture on `isAccelerated` alone | Nomad skips Canvas even when host failed to attach | Ink mode black hole |
| Consume stylus while host missing/`!hostReady` | Events never reach Flutter fallback | Pen does nothing |

### Safe patterns (keep)

- One `present` per MotionEvent after coalescing dirty rects.
- Transparent host bitmap; ink only.
- Diagnose passive (probe/flags only); live refresh only in begin/end ink.
- Attach host on activity `android.R.id.content` with `setZOrderOnTop(true)` + `bringToFront` so it sits above Readium.
- `beginInk` returns attach success; Flutter skips Canvas only when `hostLive`.
- Consume stylus only when host is ready; never consume finger.
- Persist via `nativeStrokes` without rebuilding the Flutter layer mid-session.
- Clear native ink layer on page turn (`clearInkLayer`) when `hostLive`.
- Temurin/Java 21 for Flutter Android builds when host JDK is 25+.
- Device login: wait for ≥3 EditTexts (Nomad first frame is slow).

---

## Input device (portable baseline)

EMR appears as **`Wacom-pen`** (`/dev/input/event7`, vendor `0x2d1f`). Cooked
`InputDevice` sources stylus+touchscreen; Flutter `PointerDeviceKind.stylus` /
`invertedStylus` with pressure/tilt. No Ratta SDK required for sampling.

Features: `android.software.eink`, `android.software.hteink` (not
`android.hardware.faketouch.stylus`).

## Proprietary (do not ship / do not depend)

- `com.ratta.drawpath` + `librecgnition.so` / `librPainter.so` / `DrawService`
- Notes HandWrite `service_myservice` / `superNoteNote` protocol
- `ThreadSampleEmr`, OpenCV `drawLineLive`, Wacom/Lamy LUT catalogs
- Raw `/dev/ebc` as **primary** product path (experimental O5 only; still OEM-specific)

Binder `eink` / `hteink` / `opt_service` = **refresh** control, not stroke APIs.
`sn-plugin-lib` handwriting APIs are for Notes plugin host only.

## Portable stroke math (from REA ideas, reimplemented)

In `mobile/lib/ink_pipeline.dart`: smoothstep, pressure→width, thin/EMA,
`tiltWidthFactor` (procreate-style). Do not link Notes binaries.

## Deferred

| ID | Item | Notes |
| --- | --- | --- |
| G1 | Generic Android tablet mid-stroke drawing | **Shipped** — `surface` backend; fly path `m13-tablet-ink.md` |
| G2 | Golden-tablet backends | **Nomad golden #1 shipped**; Onyx/others only with hardware smoke |
| O5 | Shelf `HTEINK_IOC_DISPAREA` wrapper | **Experimental** behind `debug.shelf.ink.ebc=1` (see below) |
| O10 | Azimuth×brush chisel | Optional feel |
| O11 | Ink marks UI / clear-all | Product |
| O12 | Stable PDF/fixed-layout anchors | After PDF reader |
| O13 | Per-vendor refresh settings | Power users, after G2 |
| Onyx (example golden) | `EpdController` DW | Only with device in hand + smoke; same `EinkRefresh` contract |

---

## Historical experiments (archive)

**2026-11-03 O1:** Framework PW callable; `postRectForPw` no-op without host bmp;
diagnose+init SIGSEGV; Flutter invalidate mid-stroke ~0.5s + select issues.

**2026-11-03–04 host-bmp + HandWrite + FastPW:** Live Surface present helped;
FastPW/SYNC_PW/`enableFullUiAuto` caused white page or no gain past ~0.5s.

**2026-11-04 EMR-only (no Surface):** Ink only after mode exit; abandoned.

**2026-11-04 locked path:** Surface + SPEED + A2 + tip lead → ~0.15–0.2s tip lag.

### Latency wins (keep)

What actually moved tip feel from ~0.5s toward Notes-like (~0.15–0.2s) on Nomad:

| Lever | Role |
| --- | --- |
| Translucent `InkHostView` Surface + host software bitmap | Visible mid-stroke plane (Flutter Canvas damage is ignored while accelerated) |
| One coalesced `present` per `MotionEvent` | Avoids ANR from per-history-sample presents |
| `EinkManager.setScreenMode(SPEED=2)` | System scribble-class refresh while inking |
| `View.setEinkUpdateMode(A2)` on the host | Fast partial waveform for overlay damage |
| Tip lead (~28 ms velocity, capped ~14 px) | Paints slightly ahead so lag *feels* smaller |
| No soft refresh / `screenRefresh` mid-stroke or on every UP | Those queue GC / sticky tip |
| Fingers not consumed | Page-turn still works; stylus-only capture |

Ink-off still does restore screen mode + one soft DU; live A2 ink looks thinner /
scratchier than the post-exit Flutter+softDu view. **Accepted** for M8 tip speed.

### Quality / “fill-in while drawing” (abandoned 2026-11-04)

User-visible problem: live ink thin/jagged; toggling drawing off “fills in” blacks.
Hypothesis was A2 vs DU. Device smoke showed otherwise:

| Attempt | Result |
| --- | --- |
| Soft DU on every pen-up | Sticky tip; fights SPEED/A2 |
| Delayed local DU `present` after UP (~90 ms) | No visible change under SPEED |
| Idle-coalesced polish (~28 ms, pressure-early arm, union across lifts) | Still no visible fill-in; speed unchanged |
| Live host DU instead of A2 (still under SPEED) | **Identical** to A2 — `setEinkUpdateMode` does not override SPEED’s look |
| Drop SPEED, keep host DU | Fill-in / solidity better for some strokes but tip feel worse — rejected |
| Surface + `/dev/ebc` DISPAREA dual-path | Dashed trail then fill-in; slower; not product |
| DISPAREA-only (`ebc_only`) | Invisible mid-stroke until ink-off soft DU |

**Conclusion:** The jump on ink-off is leave-SPEED + softDu + Flutter committed
strokes becoming the visible plane — not a missing mid-stroke polish timer.
Notes-quality mid-stroke needs a true panel overlay lane (privileged), not
view-mode flips on our Surface. Do not reopen fill-in on this stack without new
evidence; keep SPEED+A2.

**2026-11-04 O5 ebc DISPAREA experiment:** Shelf-owned `/dev/ebc` path (not Notes
`.so`). Recovered from `libeinkutils.so` + live Nomad probe + app smoke:

| Item | Value |
| --- | --- |
| Node | `/dev/ebc` world-`rw`, SELinux `rga_device` — shell + app open OK on this build |
| `HTEINK_IOC_GETINFO` | `0x48545201` — buffer must be **≥256 B** (16 B stack → `stack corruption` abort) |
| Geometry | Panel FB **1872×1404 landscape**; app UI **1404×1872 portrait** → map 90° CW |
| `HTEINK_IOC_DISPAREA` | `0x48545701` → `{l,t,r,b,offset,mode}`; mode `4`≈A2-ish, `7` default |
| Code | `shelf_ebc.cpp` / `ShelfEbc.kt`; default **off** |

Enable (Nomad USB):

```bash
adb shell setprop debug.shelf.ink.ebc 1
adb shell setprop debug.shelf.ink.ebc_only 1   # optional: no Surface present
adb shell setprop debug.shelf.ink.ebc_smoke 1  # optional: synthetic stroke on ink-enter
# toggle ink;: adb logcat --pid=$(adb shell pidof app.shelf.shelf_mobile) | grep ShelfEbc
```

Disable: `setprop … 0`. Locked SPEED+A2 path stays default.

**Lessons this session**

| Do not | Why |
| --- | --- |
| Undersized GETINFO stack buffer | SIGABRT `stack corruption detected` on launch |
| mmap `/dev/ebc` in plugin `diagnose`/probe on UI thread | ~0.5s+ stall / skipped frames; app loses focus |
| Assume screen coords == panel FB coords | Portrait UI vs landscape EPD; need rotation |
| `adb shell sendevent` EMR for smoke | SELinux denies untrusted/shell write to input |
| Trust ioctl out-params for logging DISPAREA rect | Driver may clobber the arg struct; log before ioctl |

**2026-11-04 dual-path / invisible ebc:** Surface+DISPAREA together looked
**dashed then filled in** (Surface lagging DISPAREA). DISPAREA-**only** made ink
**invisible until ink mode off** (soft DU) — `/dev/ebc` updates are not the
visible plane for our overlay. Visible mid-stroke = Surface+SPEED+A2. Leave
`debug.shelf.ink.ebc=0` unless experimenting; `ebc_only` is currently unusable.

**Risks still open:** shared panel FB vs SF; UI-thread `getPixels`+ioctl grows
with stroke length; tip-lag still behind locked path. Present worker deferred.
