# Book Orbit feature roadmap

Reference: [Book Orbit](https://github.com/bookorbit/bookorbit), reviewed 2026-11-02. This is a parity target, not a claim that Shelf already implements every Book Orbit product surface.

Shelf's shared EPUB reader is Book Orbit's Foliate/Vue reader hosted under `web/orbit-reader/` (AGPL-3.0-only, attributed in tree). Shelf does not restyle that reader to the journal theme while the Foliate host is the primary surface. Storyteller remains a reference for later listening/sync behaviors, not the default reader base.

## Mobile product shape (decided)

- **One Flutter app** builds for Android and iPhone. No separate e-ink or stylus codebases.
- **Display profile:** `eink` (default) or `lcd`. First-run onboarding asks whether the device is an e-ink display; choosing no switches to the normal LCD experience (and can be changed later in settings).
- **E-ink default on** means e-ink-friendly defaults (contrast, chrome density, refresh-oriented behavior). Mobile reading always uses the Readium navigator (`flutter_readium`); Foliate stays the web/desktop host only.
- **Platform reality:** one Flutter app; Read book fetches/caches the EPUB then opens Readium on Android and iPhone. Stylus ink overlays that same surface.

## Capability status

| Capability | Shelf status |
| --- | --- |
| First-account setup, login, session revocation | Implemented; web Settings → Account can change password (`POST /api/v1/account/password`); mobile stores session token + password in platform secure storage (silent re-login after idle expiry); server uses a 30-day sliding idle window renewed on authenticated requests; sign-in is one Argon2 verify (cached padding hash for unknown usernames) |
| Manual catalogue entries and persisted page progress | Implemented on web and shared mobile |
| Overview, library search, real catalogue/progress totals | Implemented on web; catalogue/totals on mobile |
| Android and iPhone shared client | Foundation with login, persisted secure session, catalogue, add book, record progress, Readium EPUB/PDF reader |
| Single-container Compose packaging | Implemented; published image begins after a successful main release |
| Independent semantic server/mobile releases | Workflow implemented; publication verified only after main release |
| EPUB upload/import and authenticated downloads | Implemented; exact-byte deduplication and embedded raster covers; single **Add book** action |
| EPUB reading (Book Orbit Foliate: chapters, settings, search, shortcuts, CFI/%) | Web host done; bookmarks/annotations/prefs persist on Shelf SQLite |
| Mobile EPUB reading (Readium) | Done: Read downloads/caches EPUB if needed, opens `flutter_readium`; progress/bookmarks/annotations via Shelf APIs. Default body font is **Libron** (OFL; also web classic + orbit-reader). Foliate WebView removed from mobile. |
| Display profile onboarding (`eink` default / `lcd`) | Done on mobile: first-run question, persisted preference, Settings page (cog) for e-ink/LCD, screensaver idle, scan/sync, updates, sign-out; e-ink disables animations; reader idle cover is full-bleed (`BoxFit.cover`) |
| Offline book download + progress/annotation outbox | Done: Save offline / auto-cache on Read (EPUB/PDF/CBZ) and Listen (audio formats + ZIP); catalogue local-copy icon; outbox (transport, HTTP 5xx, and HTTP 413); a 409/413 item stays queued without blocking later writes; flush on refresh and connectivity; **cached catalogue snapshot** opens downloaded books when the server is unreachable (Try again shows loading; progress/location stay queued until reconnect); **durable cover files** under the offline root (library / Continue / listen / screensaver) so art survives long offline after HTTP image cache eviction; pre-M4 localStorage one-shot migrate |
| Native mobile EPUB navigator (Readium) | Done: sole mobile reader; auto-cache on Read; bookmarks/highlights UI; selection **Define** (online Free Dictionary / Wiktionary sheet); Locator ↔ CFI/% sync; chapter+% chrome. Further Kindle-shaped enrichment: [`docs/research/mobile-reader-future.md`](research/mobile-reader-future.md) |
| Stylus / freehand ink on pages (native overlay) | **M7–M8 complete**; **M13 usable** — Nomad `ratta_pw` SPEED+A2+tip lead (G2 golden #1); G1 `surface` host without OEM on stylus Android; Flutter `noop` fallback. Further OEMs only with hardware smoke. Fly path: [`m13-tablet-ink.md`](research/m13-tablet-ink.md). |
| Folder scanning and multiple libraries | Planned |
| KEPUB, MOBI, AZW, FB2 reading | Planned (Foliate and/or native navigator once EPUB path is solid) |
| PDF reading | **M9 web + mobile PDF** — ingest + BO `pdf-v4`; mobile Readium PDF open/cache with shared `pdfpage(N)`, fit-to-page, tap-to-hide chrome, page/progress footer — `docs/research/m9-pdf-comics-leverage.md` |
| Comic archive reading | **M9 web + mobile CBZ/CBR/CB7/DjVu** — CBZ as ZIP; CBR/CB7/DjVu → ZIP-of-images at ingest (labels preserved; original on `/source`); shared page API + `cbzpage(N)`; DjVu embedded text sheet; web BO comic reader; mobile Readium ZIP path with scroll/RTL/spread prefs — same leverage doc |
| Audiobook playback and background media controls | **Usable (M10 slice 6)** — MP3/M4B/Opus/Ogg/FLAC + multi-track ZIP; **`audiolist`** (M3U / `NN (N)` folder scan → one catalogue book; mobile Listen streams or Manage offline cache); AAX→M4B; embedded M4B chapters + cover via ffprobe/ffmpeg; BO `manifest` / `assets/…/content` / `playback-state`; listen catalogue `%` is elapsed time / book duration (single-file M4B no longer stays at 0% from track index); web + mobile players (cover + chapter picker); Listen streams unless a local copy already exists; Manage → Download for offline caches the file; lock-screen via `audio_service`; Storyteller sync extras in slice 7; MO generation via Combine |
| EPUB Media Overlay read-along and alignment | **Web + mobile usable** — Foliate on web; mobile plays SMIL from the local EPUB (playlist API, disk cache, sentence highlight, page sync); Shelf *generates* MO EPUBs via Combine (`/api/v1/works` — web Manage + mobile works client); EN Foliate CTC→MO production path PASS (Four Lamps + RotK 2026-11-16); spilled large books stream on `/file`; web Foliate opens via package-file streaming (`/api/v1/epub/{id}/info` + `/file/{*path}`) instead of downloading the whole EPUB |
| Web OpenAI-compatible / Kokoro TTS | **Usable when configured** — Settings `#settings` providers; reader listen hidden until an enabled provider exists; synthesize proxied by Shelf; see `docs/research/m10-tts-listen-leverage.md` |
| Browser SpeechSynthesis | Dropped for web (not BO’s path); system voices not required |
| Mobile / e-ink listen | **Usable (M10 slices 4–5)** — server TTS when online + providers; MO read-along offline from cache; download progress; cover screensaver idle timeout in Settings |
| Annotations, highlights, searchable/exportable notes | Persisted on Shelf; BO + e-ink Readium UI; **export / search / journal notebook UI Planned** (M18) — no Manage/Insights browser of all marks yet |
| Bookmarks | Persisted on Shelf; BO + e-ink Readium UI; **cross-book notebook browser Planned** with annotations (M18) |
| Dictionary Define lookup history | **Capture usable** — successful Define lookups sync to Shelf (`dictionary_lookups` via `/api/v1/books/{id}/dictionary-lookups` + account list); **vocabulary / history UI Planned** (M19) |
| Reader preference sync across devices | Per-book + account defaults on Shelf; chrome pin stays local |
| Kobo and KOReader integrations | **Usable (M12 slices 5–6 + 12–13)** — KOReader sessions + catalog/annotation hash sync; Kobo sessions + device-token store sync (init/library/state/download). Kepub conversion and Kobo store-proxy merge deferred — fly path [`m12-stats-and-integrations.md`](research/m12-stats-and-integrations.md) |
| OPDS and Send-to-Kindle | **Usable** — OPDS Basic-auth catalog + download (`/api/v1/opds*`, Settings OPDS users); Send-to-Kindle SMTP + EPUB/PDF email with named multi-provider selection — fly path [`m12-stats-and-integrations.md`](research/m12-stats-and-integrations.md) |
| Metadata providers and cover enrichment | **Usable (M11)** — Full BO provider set (OL/Google/iTunes/AudNexus/Goodreads/Amazon + Audible/Hardcover/ComicVine/Kobo/Libro.fm/RanobeDB off-by-default or key-gated; cover search iTunes/OL/DDG/AudiobookCovers) + field rules, auto-fetch queue, Sync/Refresh; multi-cover activate; web Manage search/apply; mobile autofill/search/sync. Fly path: [`docs/research/m11-library-scale.md`](research/m11-library-scale.md) |
| Authors, series, smart scopes, collections | **Usable (M11)** — series/`series_index` (+ series entities); authors browse/entities; collections + smart scopes; folder roots/scan; catalogue pagination + filters; web Manage; mobile Kindle-shaped library (cover grid/list, search, Continue reading strip, Authors/Series/Collections browse, scopes; **In progress** / **Never started** chips use progress fraction, not SQL `open`). Design compare: [`docs/design/mobile-library-kindle-compare.html`](design/mobile-library-kindle-compare.html). Fly path: [`docs/research/m11-library-scale.md`](research/m11-library-scale.md) |
| Session-based statistics, heatmaps, streaks, Reading DNA | Session capture **usable**; Insights charts **usable** on web and **mobile** (library Insights icon + Settings → Insights) — heatmap, source bars, session timeline, streak/goal/challenge/DNA/WPM pulse, library-health via `/api/v1/insights/*`; fly path [`m12-stats-and-integrations.md`](research/m12-stats-and-integrations.md); overview average progress + catalogue `reading_status` remain |
| Annual goals, monthly challenges, achievements | **Usable (Insights)** — annual goal + monthly challenge widgets; achievements seed/evaluate + journal catalogue (`/api/v1/insights/achievements`); mobile unlock toast while reading + Insights earned list; prefs/goal capture already shipped. Fly path [`m12-stats-and-integrations.md`](research/m12-stats-and-integrations.md) |
| Hardcover, Readwise, StoryGraph | **Usable (M12 slices 9–11)** — Settings + validate + sync-now (stub-gated); import/queue/auto-sync deferred — fly path [`m12-stats-and-integrations.md`](research/m12-stats-and-integrations.md) |
| Multiple users, roles, OIDC/SSO | Planned (**M16**) — Jellyfin-like household/server: many accounts; admin controls for library visibility and whether users must request titles vs auto-approved (admins); OIDC/SSO as needed. Foundation today is one account |
| Automated ingestion and book/comic requests (*arr / Prowlarr) | Planned (**M15**) — Seerr-shaped request/discovery UX inside Shelf for books and comics ([Seerr](https://github.com/seerr-team/seerr) as the functional reference); wire Prowlarr indexers + the rest of the *arr download-client stack rather than inventing a parallel indexer path |
| Reading journal | Planned; approved design includes a journal panel |
| Localization | Planned; vendored reader ships English from Book Orbit |
| Storyteller-style synced narration, PiP, sleep timer | **Usable (M10 slice 7)** — sleep timer (web/mobile audiobook; BO TTS already); MO sync offset (±2s) on mobile; Document PiP on web audiobook; paired EPUB+audiobook (+readaloud) fold into **one library card and one shelf count** (web `libraryStats` + `/stats` hide work audio/readaloud; mobile list folds companions) with Open → Read/Listen; Manage → Merge folds same-work editions into one card (`POST /api/v1/books/merge`, `merged_into`); Manage → Combine pairs EPUB+audiobook for readalong (`POST /api/v1/works` optional `title`); Manage shows `original_filename` when known; after Combine, Read opens the MO readaloud. **Rust STAlign pipeline** (`server/src/align/`) + Combine on web; CTC emit via in-process Rust MMS ONNX (Compose only; no Whisper production path; Node ghost-story dropped). **EN Foliate CTC→MO production path at Storyteller parity (2026-11-16)** vs ST pin `2de166da` — Four Lamps gate PASS (90 clips) + RotK SoT live PASS (~12.9k clips, median ~4.5s, not SMIL-collapse). Living gap map `docs/research/storyteller-align-parity.md`: quality residuals **shipped** (CLDR/words, BacktraceGraph + token-span, model.ts/`ResolvedPos`, Intl, report, WebPub roles/`inferPageCount`/toc·landmarks, VAD + UTF-16 timeline, STEM `blocks()`). Intentional leftovers: Shelf soft-fail, ICU/CJK (ST default off), grapheme Unicode-scalar shortcut, Whisper production omit, package-file streaming deferred. Mobile plays MO + lists `/works`, folds by `book_works`; web Manage Merge/Combine split as above |
| Signed Android/iOS distribution and stores | Android sideload self-update via GitHub `mobile-v*` Releases (Settings → Check for updates); optional CI upload keystore secrets for stable signing. Play/TestFlight/App Store still deferred; iOS remains unsigned IPA |

## Implementation milestones (ordered for mutual benefit)

1. **Stabilize the Book Orbit web reader host** — done: file open, CFI restore/save, Foliate assets, navigation, CI build of `web/orbit-reader`, AGPL attribution. No Shelf journal restyle of that chrome.

2. **Mobile online reader (shared app, both platforms)** — superseded: mobile no longer embeds Foliate WebView; Read always uses Readium after ensuring a local EPUB cache (download when online). Foliate remains the web host only.

3. **Display profile onboarding** — done: persist `eink` vs `lcd` from first-run (“Are you using an e-ink display?”), retoggle from connect/library settings. E-ink disables animations; reading path is Readium regardless of profile.

4. **Persist reader data on Shelf** — done: bookmarks, highlights/notes, per-book preferences, and account reader defaults in SQLite; Foliate adapter uses those APIs (no localStorage for those paths). CFI/% remains the position contract. Unblocks web ↔ mobile sync and gives ink/highlights a server home before native drawing.

5. **Offline downloads + sync outbox** — done: Save offline stores EPUB bytes; Read auto-downloads when online and uncached; sync outbox queues failed progress/location/bookmark/annotation/prefs writes (including HTTP 413) and flushes on library refresh. A 409 or 413 item does not stall later session or location writes.

6. **Native mobile navigator** — done: `flutter_readium` is the only mobile EPUB reader (e-ink and LCD, online and offline once cached).

7. **Stylus ink overlay + stroke sync (+ tilt)** — done: Flutter ink over e-ink Readium (`Listener` stylus/eraser only), `ink_pipeline` (smoothstep + pressure→width + thin/EMA + REA `procreateStyleWidth` tilt factor; Lamy LUT skipped), `InkPoint` stores tilt/orientation, annotations `style: "ink"`, page-scoped redraw via stroke CFI, ink hidden from highlights list. Nomad via `Wacom-pen` MotionEvents. Reflowable EPUB ink is best-effort until PDF.

7.5. **Tilt / calligraphy width** — done in the M7 PR: `tiltWidthFactor` + orientation capture. Azimuth×brush-dir calligraphy blend still unused (Ratta logged it; width return did not need it).

8. **E-ink partial-refresh adapters** — **complete for SuperNote Nomad** (2026-11-04): Dart `EinkRefresh` + Shelf `InkHostView` + SPEED/A2/tip lead (~0.15–0.2s tip lag). Not Notes HandWrite/PWCore. Live A2 thinner until ink-off softDu — accepted. Experimental `/dev/ebc` DISPAREA stays opt-in (`debug.shelf.ink.ebc`), not default. Other Android tablets stay Flutter Canvas (`noop`). Lessons + do-not-retread: `docs/research/nomad-stylus.md`.

9. **PDF and comic readers** — web PDF + mobile Readium PDF done; web + mobile CBZ/CBR/CB7/DjVu done (ZIP-normalized ingest, `/source` originals, DjVu text sheet, mobile comic view prefs). **Leverage map:** [`docs/research/m9-pdf-comics-leverage.md`](research/m9-pdf-comics-leverage.md).

10. **TTS and media overlays** — fly path in [`docs/research/m10-tts-listen-leverage.md`](research/m10-tts-listen-leverage.md): (1) dropped browser SpeechSynthesis, (2) OpenAI-compatible/Kokoro, (3) web media overlays, (4) mobile server TTS, (5) mobile media overlays, (6) standalone audiobook player, (7) Storyteller extras (sleep timer, sync offset, PiP, alignment).

11. **Library scale and organization + metadata enrichment** — folder scanning, editable metadata, authors/series/scopes/collections, storage/performance, providers, multi-cover, auto-fetch/sync (absorbs former M17). **Fly path:** [`docs/research/m11-library-scale.md`](research/m11-library-scale.md). **Shipped** on `feat/m11-library-scale`.

12. **Rich stats and external integrations** — session heatmaps, streaks, goals; Kobo/KOReader/OPDS; Hardcover/Readwise/StoryGraph. Multi-user/OIDC lives in M16; *arr request UX in M15. Capture **shipped**; Insights chart slices **1–4 usable**; KOReader/Kobo **session injectors usable** (slices 5–6); OPDS **usable** (slice 7); Send-to-Kindle **usable** (slice 8); M12 leftovers slices 9–14 usable (outbound sync + KOReader catalog + Kobo store + multi-provider Kindle) — fly path [`docs/research/m12-stats-and-integrations.md`](research/m12-stats-and-integrations.md). Capture inventory: [`docs/research/m12-stats-inventory.md`](research/m12-stats-inventory.md).

13. **Post-M8 drawing: generic tablet ink → golden OEM backends (G1 → G2)** — **Usable** on `feat/m13-tablet-ink`. G1: portable `surface` mid-stroke (`InkHostView` without OEM) + Nomad `ratta_pw` SPEED/A2. G2: Nomad golden #1; further OEMs (e.g. Onyx) only with hardware smoke — not invented here. Fly path: [`docs/research/m13-tablet-ink.md`](research/m13-tablet-ink.md). Ledger: [`docs/research/nomad-stylus.md`](research/nomad-stylus.md).

14. **Native Rust CTC emit (replace in-image ghost-story)** — **Usable**: STEM harness + Rust `mms_emit` (Lamp golden ≤0.04 abs) + production Combine wired in-process; Node ghost-story removed from image/entrypoint; model cache still `/data/ghost-story/models`. Fly path: [`docs/research/m14-ctc-emit.md`](research/m14-ctc-emit.md). Deferred leftovers: language/dtype/range opts, CUDA/WebGPU EP wiring, optional RotK battery.

15. **Book/comic requests via *arr stack (Seerr-shaped)** — Seerr-like request and discovery inside Shelf for books and comics ([Seerr](https://github.com/seerr-team/seerr) as reference — MIT, Jellyfin/Plex/Emby request manager). Integrate Prowlarr indexers and the same download clients the rest of the *arr stack already uses; do not invent a parallel indexer/download path. Scope is books/comics/audiobooks for Shelf, not movies/TV.

16. **Multi-user (Jellyfin-like) + admin request policy** — many accounts on one Shelf instance; admin controls for what users can see (library visibility / scopes) and whether requests require approval or auto-approve (e.g. admins auto-approved, members request). OIDC/SSO as needed. Builds on M15 request flow when both ship.

17. **Metadata providers + multi-cover select** — **Absorbed into M11** (providers, field rules, auto-fetch/sync, multi-cover gallery).

18. **Reader notebook UI (bookmarks + highlights/annotations)** — journal / Manage / Insights surface to browse, search, and export marks already stored on Shelf. Capture APIs already exist; this milestone is the UI/UX only. Does not block M13–M16.

19. **Defined-words vocabulary UI** — browse words looked up via Define over time (and per book), using `dictionary_lookups` history. Capture sync ships ahead of this UI so live lookups are not lost. Does not block M13–M16. Capture note: [`docs/research/mobile-reader-future.md`](research/mobile-reader-future.md).

**Explicitly out of milestones (REA closed):** clone `ThreadSampleEmr`; ship OpenCV/`librPainter`; port Wacom G12/G14/Lamy LUT catalogs; Notes HandWrite/PWCore EMR. Raw `/dev/ebc` DISPAREA is an **optional Nomad experiment** (`debug.shelf.ink.ebc`), not the default product path.

Every milestone needs a branch/PR, meaningful tests, updated API contracts, and an accurate entry in the table above. Do not implement document parsers from scratch or provision paid services to fill a gap. Prefer one Flutter app with feature flags/profiles over forked products. Prefer Book Orbit's AGPL Foliate reader (with attribution) for the **web** experience; mobile EPUB reading is Readium-only.

## Deferred follow-ups (closed)

Former M4/M5 ultra cuts, now shipped: connectivity outbox flush, HTTP 5xx enqueue, pre-M4 localStorage one-shot migrate. M6: `flutter_readium` is the only mobile EPUB reader (auto-cache on Read); Foliate WebView removed from the app.

## EPUB / Foliate host handoff, 2026-11-02

Shelf vendors Book Orbit's EPUB reader and Foliate under `web/orbit-reader/` and serves the Vite build from the Rust binary. Opening `/reader?id=` loads that SPA. Progress uses Shelf's location API. Bookmarks, annotations, dictionary Define lookups, and reader preferences/defaults hit Shelf SQLite APIs. Fonts, TTS backends, and media overlays remain stubbed locally where Shelf has no API yet.

The previous epub.js page (`web/reader.js`) is no longer routed. Import bounds and digest rules from decision 0003 remain. Decision 0004 records the Book Orbit base. Web and mobile use one **Add book** EPUB import action (manual-entry UI and fixed byte ceilings removed earlier).
