# Mobile reader — possible future enrichment (Kindle-shaped)

**Status:** ideas only — not scheduled. Capture wishlist for Shelf’s Flutter/Readium e-ink reader so agents do not re-derive Kindle chrome from scratch.
**Today:** Readium EPUB/PDF/CBZ; bookmarks/highlights; selection Define (online dictionary sheet); listen (TTS/MO); chapter title + % in chrome footer when controls are up; session metrics capture.
**Related:** [`docs/parity.md`](../parity.md) (native mobile EPUB / annotations rows), `.cursor/skills/shelf-eink-android/SKILL.md` (Nomad QA).

When picking work, prefer e-ink-first (light paper / black ink, no motion chrome) and keep Foliate web reader separate unless a feature is intentionally shared.

---

## Footer / progress

Kindle: cycle via footer tap or **Aa → More → Reading Progress**.

| Idea | Notes |
| --- | --- |
| Time left in chapter | Estimate from recent pace (needs session/page timing) |
| Time left in book | Same, whole-title estimate |
| Page in book | When a page-list / fixed pages exist (PDF/CBZ already closer) |
| Location in book | Stable digital location # (Kindle-style; not CFI verbatim) |
| None | Hide the cycling progress metric |
| Percentage read | Keep lower-right (or equivalent); separate from the cycle |
| Tap footer to cycle modes | Kindle’s primary UX for switching the above |

Shelf already shows chapter (when known) + % when chrome is up.

---

## Chrome when you tap

| Idea | Shelf today (rough) |
| --- | --- |
| Book title (top) | Yes |
| Clock while reading (optional) | No |
| Font / layout (Aa): size, font, margins, spacing, orientation, theme | Partial / missing as a unified Aa sheet |
| Go to: TOC, cover, beginning, page/location | Incomplete vs Kindle |
| Bookmarks / notebook (notes + highlights list) | **Possible future (parity M18)** — marks already sync to Shelf; no journal/Manage/Insights notebook browser yet (in-reader lists only). Prefer a searchable notebook when users need all bookmarks/highlights outside the open book. |
| Search in book | No |
| Share / Goodreads | No (store-oriented; low priority for self-hosted) |

---

## In-book tools

| Idea | Notes |
| --- | --- |
| Dictionary on long-press | **Done (online):** selection **Define** → in-reader sheet via Free Dictionary API with Wiktionary fallback (same providers as Book Orbit). Successful lookups sync to Shelf (`dictionary_lookups`). |
| Defined-words vocabulary / history UI | **Possible future (parity M19)** — browse every word defined over time (and per book). Capture API already records lookups; do not rebuild capture when shipping this UI. |
| Offline / bundled dictionary | **Possible future** — ship a local pack (e.g. StarDict or similar) so Define works air-gapped on Nomad. Deferred from the online Define pass: not feasible as a small change (asset size, packaging, license, and lookup wiring). Prefer when offline reading needs define without network. |
| Wikipedia / translation / web lookup | No |
| X-Ray (people, terms, images) | No — heavy content enrichment |
| Page Flip (skim without losing place) | No |
| Continuous scroll vs paginated | Readium defaults; user toggle TBD |
| WhisperSync-style read ↔ audiobook | Partial via companions / listen; not Kindle WhisperSync |

---

## Library (not in-reader)

| Idea | Shelf today |
| --- | --- |
| % on cover / list | Yes (progress on library cards) |

---

## Explicit non-goals for this note

- No commitment to pin-for-pin Kindle parity.
- No Goodreads/Amazon account coupling required for core reading.
- Web Foliate chrome stays under Book Orbit decision 0004 unless separately scoped.
