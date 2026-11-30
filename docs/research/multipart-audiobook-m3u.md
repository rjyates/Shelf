# Multi-file audiobooks (M3U / split MP3s)

**Status:** implemented (2026-11-29) as format `audiolist` — M3U-first folder scan packs ordered track refs (no multi-GB ZIP copy); `NN (N)` heuristic fallback. Mobile: Listen streams via manifest/asset API; Manage → Download for offline caches per-track files + manifest. Web treats as playable audio.
**Trigger:** library folders like *Words of Radiance* with `Title NN (N).mp3` × N, plus `.m3u`, cover `.jpg`, `.nfo`, and sometimes a partial EPUB (`(1 of 5)`).
**Related:** folder scan (`library_org::library_scan`), single-file `import_audio`, multi-track `import_audio_zip` / `audiozip` manifests; Merge (same-work fold) vs Combine (EPUB+audio readalong).

---

## Problem today

Folder scan walks every file whose extension is in `SCAN_EXTENSIONS` and calls `ingest_bytes` **once per file**. Each `.mp3` becomes its own catalogue row. A 43-part Audible-style rip therefore becomes **43 books** (plus a separate EPUB row), not one audiobook.

What already works as **one** book:

- A **ZIP of audio tracks** (`audiozip`) — tracks ordered **lexicographically** inside the archive (`audiobook::audio_zip_track_names`).
- A single `.m4b` / single `.mp3`.

What is ignored by scan: `.m3u`, `.m3u8`, `.nfo`, `.jpg` (not in `SCAN_EXTENSIONS`).

Manual **Merge** can fold same-work rows after the fact, but doing that for dozens of parts is not a usable import path.

---

## What the `.m3u` gives us

A typical release playlist is plain M3U / extended M3U:

```text
#EXTM3U
#EXTINF:-1,Brandon Sanderson - Words of Radiance 01 (43)
Brandon Sanderson - Words of Radiance 01 (43).mp3
#EXTINF:-1,Brandon Sanderson - Words of Radiance 02 (43)
Brandon Sanderson - Words of Radiance 02 (43).mp3
…
```

| Field | Useful for Shelf? |
| --- | --- |
| **Entry order** | **Yes — authoritative play order** when the file is present |
| `#EXTINF` duration | Optional chapter/track length hint (often `-1` / unknown) |
| `#EXTINF` title | Display name per track; usually mirrors the filename |
| Paths | Relative filenames in the same directory (resolve against the playlist’s parent) |
| ISBN / ASIN / series | **No** — not in M3U; may appear in `.nfo` or ID3 tags |

So: **use the M3U for membership + order**. Title/author still come from ID3 (preferred), filename heuristics, sidecar cover, or later metadata fetch — same as today’s audio import.

Filename pattern `… 01 (43).mp3` is a strong **fallback** when no playlist exists (zero-padded index + total), but playlist order wins when both disagree.

---

## Recommended product behavior

**One shelf book per audiobook directory**, not one per track.

### Scan algorithm (proposed)

When scanning a directory tree:

1. **Group by directory** before ingest (do not ingest loose audio until the directory’s grouping decision is made).
2. If the directory contains one or more `.m3u` / `.m3u8`:
   - Parse the first usable playlist (skip empty / missing targets).
   - Resolve entries that exist as audio files under that directory.
   - Build **one** `audiozip` (or an equivalent multi-track storage format) in **playlist order**.
   - Prefer a sibling cover image (`*.jpg` / `*.png` matching the title) as the book cover when tags lack one.
   - Skip those track files from individual ingest; skip the `.m3u` itself as a book.
3. Else if the directory has **≥2** audio files and a shared stem / `NN (N)` pattern (or all share the same ID3 album tag):
   - Treat as one multi-track book ordered by zero-padded track number, then lexicographic name.
4. Else: keep today’s per-file ingest (single-file audiobooks, mixed folders).
5. Non-audio (EPUB/PDF/…) in the same folder remain **separate** books (Combine later for readalong). Multi-part EPUBs (`(1 of 5)`) are a **separate** gap — do not pretend M3U solves them.

### Upload UX (optional follow-on)

- Accept `.m3u` + referenced files via a zip upload, or “import folder” that applies the same grouping.
- Document: “prefer one ZIP of tracks, or leave an `.m3u` beside the parts.”

### Out of scope for v1 of this slice

- Parsing `.nfo` for metadata.
- Auto-Combine with the EPUB in the same folder.
- Rewriting already-imported 43-row libraries (offer a one-shot “regroup from folder” / re-scan later if needed).

---

## Implementation sketch (when scheduled)

| Piece | Change |
| --- | --- |
| `library_org::collect_scan_files` / `library_scan` | Directory-aware grouping; M3U parse helper |
| New small module or `audiobook` helper | `parse_m3u(text) -> Vec<PathBuf>` (ignore comments except `#EXTINF` association) |
| Ingest | Pack ordered tracks into ZIP bytes → existing `import_audio_zip` path |
| Tests | Fixture dir with 3 MP3s + M3U → one book, 3 manifest tracks in order; no M3U + `01 (03)` heuristic; single MP3 unchanged |
| Docs | README folder-scan note; `docs/parity.md` when usable |

Reuse **`audiozip`** rather than a new format so playback/manifest already work.

---

## Workaround until shipped

Zip the numbered MP3s (names already zero-padded so lexicographic order matches play order) and import/scan the ZIP as one audiobook. Or point scan at a tree that only contains that ZIP.

---

## Decision log

| Date | Decision |
| --- | --- |
| 2026-11-29 | Research only; implement when scheduled. M3U = order + membership; not full bibliographic metadata. |
