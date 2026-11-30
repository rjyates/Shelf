//! Multi-file audiobooks from folder scan: `.m3u` order (or `NN (N)` heuristic).
//!
//! Stored as format `audiolist` — a small JSON manifest that points at track files
//! under the library root (no multi-GB ZIP copy). Playback opens each track path.

use super::*;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashSet};
use std::path::{Path, PathBuf};

pub(crate) const FORMAT: &str = "audiolist";
const SCHEMA: &str = "shelf.audiolist.v1";

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub(crate) struct AudiolistTrack {
    /// Filename relative to `base` (no path separators).
    pub file: String,
    pub format: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub duration_sec: Option<u64>,
    pub size_bytes: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub(crate) struct AudiolistDoc {
    pub schema: String,
    /// Absolute directory containing the tracks (canonical).
    pub base: String,
    pub tracks: Vec<AudiolistTrack>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cover_file: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct M3uEntry {
    pub file: String,
    pub title: Option<String>,
    pub duration_sec: Option<u64>,
}

/// Parse extended or plain M3U. Paths are basename-only after strip; `#` comments skipped.
pub(crate) fn parse_m3u(text: &str) -> Vec<M3uEntry> {
    let mut out = Vec::new();
    let mut pending_title: Option<String> = None;
    let mut pending_duration: Option<u64> = None;
    for raw in text.lines() {
        let line = raw.trim();
        if line.is_empty() {
            continue;
        }
        if line.starts_with('#') {
            if let Some(rest) = line.strip_prefix("#EXTINF:") {
                let (dur_s, title_s) = match rest.split_once(',') {
                    Some((d, t)) => (d.trim(), t.trim()),
                    None => (rest.trim(), ""),
                };
                pending_duration =
                    dur_s.parse::<i64>().ok().and_then(
                        |d| {
                            if d >= 0 {
                                Some(d as u64)
                            } else {
                                None
                            }
                        },
                    );
                pending_title = if title_s.is_empty() {
                    None
                } else {
                    Some(title_s.to_string())
                };
            }
            continue;
        }
        let path = line.replace('\\', "/");
        let file = Path::new(&path)
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or(line)
            .to_string();
        if file.is_empty() || file.contains('/') {
            pending_title = None;
            pending_duration = None;
            continue;
        }
        out.push(M3uEntry {
            file,
            title: pending_title.take(),
            duration_sec: pending_duration.take(),
        });
    }
    out
}

fn audio_ext(name: &str) -> Option<&'static str> {
    let ext = Path::new(name)
        .extension()
        .and_then(|e| e.to_str())?
        .to_ascii_lowercase();
    match ext.as_str() {
        "mp3" => Some("mp3"),
        "m4b" | "m4a" => Some("m4b"),
        "opus" => Some("opus"),
        "ogg" | "oga" => Some("ogg"),
        "flac" => Some("flac"),
        _ => None,
    }
}

fn is_safe_rel_file(name: &str) -> bool {
    !name.is_empty()
        && !name.contains('/')
        && !name.contains('\\')
        && name != "."
        && name != ".."
        && !name.starts_with('.')
}

/// Filename part marker → `(index, total)`.
/// `total == 0` means Bindery `Part NN` (unknown total; consecutive parts decide).
fn part_index_total(name: &str) -> Option<(u32, u32)> {
    let stem = Path::new(name).file_stem()?.to_str()?;
    if let Some(nn_tt) = part_index_nn_tt(stem) {
        return Some(nn_tt);
    }
    part_index_part_nn(stem)
}

/// Trailing ` NN (TT)` (e.g. Words of Radiance 01 (43)).
fn part_index_nn_tt(stem: &str) -> Option<(u32, u32)> {
    let bytes = stem.as_bytes();
    let mut i = bytes.len();
    if i < 4 || bytes[i - 1] != b')' {
        return None;
    }
    i -= 1;
    let total_end = i;
    while i > 0 && bytes[i - 1].is_ascii_digit() {
        i -= 1;
    }
    if i == total_end || bytes.get(i.wrapping_sub(1)) != Some(&b'(') {
        return None;
    }
    let total: u32 = std::str::from_utf8(&bytes[i..total_end])
        .ok()?
        .parse()
        .ok()?;
    i -= 1; // '('
    while i > 0 && bytes[i - 1].is_ascii_whitespace() {
        i -= 1;
    }
    let idx_end = i;
    while i > 0 && bytes[i - 1].is_ascii_digit() {
        i -= 1;
    }
    if i == idx_end {
        return None;
    }
    let index: u32 = std::str::from_utf8(&bytes[i..idx_end]).ok()?.parse().ok()?;
    if index == 0 || total == 0 || index > total {
        return None;
    }
    Some((index, total))
}

/// Bindery `… - Part NN` (total unknown → 0).
fn part_index_part_nn(stem: &str) -> Option<(u32, u32)> {
    let lower = stem.to_ascii_lowercase();
    let marker = " - part ";
    let pos = lower.rfind(marker)?;
    let after = stem[pos + marker.len()..].trim();
    if after.is_empty() || !after.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let index: u32 = after.parse().ok()?;
    if index == 0 {
        return None;
    }
    Some((index, 0))
}

fn strip_part_suffix(stem: &str) -> String {
    if let Some((index, total)) = part_index_total(&format!("{stem}.mp3")) {
        if total == 0 {
            let padded = format!(" - Part {index:02}");
            let plain = format!(" - Part {index}");
            if let Some(prefix) = stem
                .strip_suffix(&padded)
                .or_else(|| stem.strip_suffix(&plain))
                .or_else(|| {
                    let lower = stem.to_ascii_lowercase();
                    let needle = format!(" - part {index:02}");
                    let needle2 = format!(" - part {index}");
                    if lower.ends_with(&needle) {
                        Some(&stem[..stem.len() - needle.len()])
                    } else if lower.ends_with(&needle2) {
                        Some(&stem[..stem.len() - needle2.len()])
                    } else {
                        None
                    }
                })
            {
                return prefix.trim().to_string();
            }
        } else {
            let suffix = format!(" {index:02} ({total})");
            let alt = format!(" {index} ({total})");
            if let Some(prefix) = stem
                .strip_suffix(&suffix)
                .or_else(|| stem.strip_suffix(&alt))
            {
                return prefix.trim().to_string();
            }
        }
    }
    stem.to_string()
}

fn parts_are_complete(total: u32, parts: &[(u32, String)]) -> bool {
    if parts.len() < 2 {
        return false;
    }
    let mut idxs: Vec<u32> = parts.iter().map(|(i, _)| *i).collect();
    idxs.sort_unstable();
    idxs.dedup();
    if idxs.len() != parts.len() || idxs[0] != 1 {
        return false;
    }
    if total == 0 {
        idxs.windows(2).all(|w| w[1] == w[0] + 1)
    } else {
        parts.len() as u32 == total && idxs.windows(2).all(|w| w[1] == w[0] + 1)
    }
}

/// Bindery / Shelf M3U stems are `Title - Author` (last ` - ` is the author).
fn title_author_from_stem(stem: &str) -> (String, String) {
    let cleaned = stem.replace('_', " ");
    let cleaned = cleaned.split_whitespace().collect::<Vec<_>>().join(" ");
    if let Some(pos) = cleaned.rfind(" - ") {
        let title = cleaned[..pos].trim();
        let author = cleaned[pos + 3..].trim();
        if !author.is_empty() && !title.is_empty() {
            return (title.to_string(), author.to_string());
        }
    }
    (cleaned, String::new())
}

fn pick_cover(dir: &Path, preferred_stem: Option<&str>) -> Option<String> {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return None;
    };
    let mut images: Vec<String> = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let name = entry.file_name().to_string_lossy().into_owned();
        if !is_safe_rel_file(&name) {
            continue;
        }
        let ext = path
            .extension()
            .and_then(|e| e.to_str())
            .map(|e| e.to_ascii_lowercase());
        if matches!(ext.as_deref(), Some("jpg" | "jpeg" | "png" | "webp")) {
            images.push(name);
        }
    }
    if images.is_empty() {
        return None;
    }
    images.sort();
    if let Some(stem) = preferred_stem {
        let lower = stem.to_ascii_lowercase();
        if let Some(hit) = images.iter().find(|n| {
            Path::new(n)
                .file_stem()
                .and_then(|s| s.to_str())
                .map(|s| s.eq_ignore_ascii_case(&lower))
                .unwrap_or(false)
        }) {
            return Some(hit.clone());
        }
    }
    images.into_iter().next()
}

fn build_doc(
    base: &Path,
    entries: &[(String, Option<String>, Option<u64>)],
    cover_file: Option<String>,
) -> ApiResult<AudiolistDoc> {
    let base_canon = base.canonicalize().map_err(|_| {
        ApiError(
            StatusCode::BAD_REQUEST,
            "Audiobook folder could not be resolved.",
        )
    })?;
    let mut tracks = Vec::new();
    for (file, title, duration_sec) in entries {
        if !is_safe_rel_file(file) {
            continue;
        }
        let Some(format) = audio_ext(file) else {
            continue;
        };
        let path = base_canon.join(file);
        let meta = std::fs::metadata(&path).map_err(|_| {
            ApiError(
                StatusCode::BAD_REQUEST,
                "Audiobook track listed in the playlist is missing.",
            )
        })?;
        if !meta.is_file() {
            return Err(ApiError(
                StatusCode::BAD_REQUEST,
                "Audiobook track listed in the playlist is missing.",
            ));
        }
        tracks.push(AudiolistTrack {
            file: file.clone(),
            format: format.to_string(),
            title: title.clone(),
            duration_sec: *duration_sec,
            size_bytes: meta.len(),
        });
    }
    if tracks.len() < 2 {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Split audiobook needs at least two tracks.",
        ));
    }
    Ok(AudiolistDoc {
        schema: SCHEMA.into(),
        base: base_canon.to_string_lossy().into_owned(),
        tracks,
        cover_file,
    })
}

/// Try to build an audiolist from an M3U in `dir`.
pub(crate) fn from_m3u_dir(
    dir: &Path,
    m3u_path: &Path,
) -> ApiResult<(AudiolistDoc, String, String)> {
    let text = std::fs::read_to_string(m3u_path).map_err(|_| {
        ApiError(
            StatusCode::BAD_REQUEST,
            "Could not read the audiobook playlist.",
        )
    })?;
    let parsed = parse_m3u(&text);
    if parsed.is_empty() {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Audiobook playlist has no tracks.",
        ));
    }
    let entries: Vec<_> = parsed
        .into_iter()
        .map(|e| (e.file, e.title, e.duration_sec))
        .collect();
    let stem = m3u_path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("audiobook");
    let cover = pick_cover(dir, Some(stem));
    let doc = build_doc(dir, &entries, cover)?;
    let (title, author) = title_author_from_stem(stem);
    Ok((doc, title, author))
}

/// Heuristic: ≥2 audio files sharing `NN (N)` with the same total, or same stripped stem.
pub(crate) fn from_part_heuristic(dir: &Path) -> ApiResult<(AudiolistDoc, String, String)> {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Could not read the audiobook folder.",
        ));
    };
    let mut audio: Vec<String> = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_file() {
            continue;
        }
        let name = entry.file_name().to_string_lossy().into_owned();
        if !is_safe_rel_file(&name) || audio_ext(&name).is_none() {
            continue;
        }
        audio.push(name);
    }
    if audio.len() < 2 {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Split audiobook needs at least two tracks.",
        ));
    }
    audio.sort();

    // Group by (stripped stem, total) when `NN (N)` is present.
    let mut by_key: BTreeMap<(String, u32), Vec<(u32, String)>> = BTreeMap::new();
    let mut unparsed = Vec::new();
    for name in &audio {
        if let Some((index, total)) = part_index_total(name) {
            let stem = Path::new(name)
                .file_stem()
                .and_then(|s| s.to_str())
                .unwrap_or(name);
            let key_stem = strip_part_suffix(stem);
            by_key
                .entry((key_stem, total))
                .or_default()
                .push((index, name.clone()));
        } else {
            unparsed.push(name.clone());
        }
    }

    let chosen = by_key
        .into_iter()
        .filter(|((_, total), parts)| parts_are_complete(*total, parts))
        .max_by_key(|(_, parts)| parts.len());

    let (stem_for_title, mut ordered_files) = if let Some(((stem, _), mut parts)) = chosen {
        parts.sort_by_key(|(i, _)| *i);
        let files: Vec<String> = parts.into_iter().map(|(_, n)| n).collect();
        (stem, files)
    } else if unparsed.is_empty() && audio.len() >= 2 {
        // All had part markers but totals mismatched — fall back to sorted audio names
        // only when they share one strip prefix.
        let stems: Vec<_> = audio
            .iter()
            .map(|n| {
                let stem = Path::new(n)
                    .file_stem()
                    .and_then(|s| s.to_str())
                    .unwrap_or(n);
                strip_part_suffix(stem)
            })
            .collect();
        if stems.iter().all(|s| s == &stems[0]) && !stems[0].is_empty() {
            (stems[0].clone(), audio.clone())
        } else {
            return Err(ApiError(
                StatusCode::BAD_REQUEST,
                "Could not detect a split audiobook set in this folder.",
            ));
        }
    } else {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Could not detect a split audiobook set in this folder.",
        ));
    };

    // Stable order by part index when present, else name.
    ordered_files.sort_by(|a, b| match (part_index_total(a), part_index_total(b)) {
        (Some((ia, _)), Some((ib, _))) => ia.cmp(&ib).then_with(|| a.cmp(b)),
        _ => a.cmp(b),
    });

    let entries: Vec<_> = ordered_files.into_iter().map(|f| (f, None, None)).collect();
    let cover = pick_cover(dir, Some(&stem_for_title));
    let doc = build_doc(dir, &entries, cover)?;
    let (title, author) = title_author_from_stem(&stem_for_title);
    Ok((doc, title, author))
}

pub(crate) fn doc_bytes(doc: &AudiolistDoc) -> ApiResult<Vec<u8>> {
    serde_json::to_vec(doc).map_err(|_| {
        ApiError(
            StatusCode::INTERNAL_SERVER_ERROR,
            "Could not encode the audiobook playlist.",
        )
    })
}

pub(crate) fn parse_doc(bytes: &[u8]) -> ApiResult<AudiolistDoc> {
    let doc: AudiolistDoc = serde_json::from_slice(bytes).map_err(|_| {
        ApiError(
            StatusCode::INTERNAL_SERVER_ERROR,
            "Could not read the audiobook playlist.",
        )
    })?;
    if doc.schema != SCHEMA || doc.tracks.len() < 2 {
        return Err(ApiError(
            StatusCode::INTERNAL_SERVER_ERROR,
            "Invalid audiobook playlist.",
        ));
    }
    Ok(doc)
}

pub(crate) fn track_path(doc: &AudiolistDoc, sequence: usize) -> ApiResult<(PathBuf, String)> {
    let track = doc.tracks.get(sequence).ok_or(ApiError(
        StatusCode::NOT_FOUND,
        "Audiobook asset not found.",
    ))?;
    if !is_safe_rel_file(&track.file) {
        return Err(ApiError(
            StatusCode::INTERNAL_SERVER_ERROR,
            "Invalid audiobook track path.",
        ));
    }
    let base = PathBuf::from(&doc.base);
    if base.is_relative() || doc.base.contains("..") {
        return Err(ApiError(
            StatusCode::INTERNAL_SERVER_ERROR,
            "Invalid audiobook base path.",
        ));
    }
    let path = base.join(&track.file);
    // Ensure resolved path stays under base (no symlink escape after join).
    let canon_base = base.canonicalize().map_err(|_| {
        ApiError(
            StatusCode::INTERNAL_SERVER_ERROR,
            "Audiobook folder is no longer available.",
        )
    })?;
    let canon = path
        .canonicalize()
        .map_err(|_| ApiError(StatusCode::NOT_FOUND, "Audiobook track file is missing."))?;
    if !canon.starts_with(&canon_base) {
        return Err(ApiError(
            StatusCode::INTERNAL_SERVER_ERROR,
            "Invalid audiobook track path.",
        ));
    }
    Ok((canon, track.format.clone()))
}

fn read_cover_bytes(doc: &AudiolistDoc) -> Option<(Vec<u8>, &'static str)> {
    let name = doc.cover_file.as_deref()?;
    if !is_safe_rel_file(name) {
        return None;
    }
    let path = Path::new(&doc.base).join(name);
    let bytes = std::fs::read(path).ok()?;
    let mime = match Path::new(name)
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| e.to_ascii_lowercase())
        .as_deref()
    {
        Some("png") => "image/png",
        Some("webp") => "image/webp",
        _ => "image/jpeg",
    };
    Some((bytes, mime))
}

/// Insert one catalogue row for a split audiobook directory.
pub(crate) fn ingest(
    db: &mut Connection,
    user: i64,
    doc: &AudiolistDoc,
    title: &str,
    author: &str,
    data_dir: &Path,
) -> ApiResult<(i64, bool)> {
    let bytes = doc_bytes(doc)?;
    let digest = format!("{:x}", Sha256::digest(&bytes));
    let tx = db.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
    if let Some(id) = tx
        .query_row(
            "SELECT b.id FROM books b JOIN epub_files f ON f.book_id=b.id WHERE b.user_id=? AND f.digest=?",
            params![user, digest],
            |r| r.get::<_, i64>(0),
        )
        .optional()?
    {
        return Ok((id, true));
    }
    let title = if title.trim().is_empty() {
        "Untitled audiobook"
    } else {
        title.trim()
    };
    tx.execute(
        "INSERT INTO books(user_id,title,author,total_pages) VALUES (?,?,?,1)",
        params![user, title, author],
    )?;
    let id = tx.last_insert_rowid();
    let (content, storage_path) = store_book_bytes(data_dir, &digest, FORMAT, &bytes)?;
    let (cover, cover_mime) = match read_cover_bytes(doc) {
        Some((c, m)) => (Some(c), Some(m)),
        None => (None, None),
    };
    tx.execute(
        "INSERT INTO epub_files(book_id,digest,content,cover,cover_mime,format,storage_path,original_filename)
         VALUES (?,?,?,?,?,?,?,?)",
        params![
            id,
            digest,
            content,
            cover,
            cover_mime,
            FORMAT,
            storage_path,
            if author.trim().is_empty() {
                format!("{title}.m3u")
            } else {
                format!("{title} - {}.m3u", author.trim())
            },
        ],
    )?;
    tx.commit()?;
    Ok((id, false))
}

/// Discover split sets under `root`. Returns (doc, title, author, consumed_audio_paths).
pub(crate) fn discover_in_tree(
    root: &Path,
    cap_dirs: usize,
) -> Vec<(AudiolistDoc, String, String, HashSet<PathBuf>)> {
    let mut out = Vec::new();
    let mut stack = vec![root.to_path_buf()];
    let mut seen_dirs = 0usize;
    while let Some(dir) = stack.pop() {
        let Ok(entries) = std::fs::read_dir(&dir) else {
            continue;
        };
        let mut children = Vec::new();
        let mut m3us = Vec::new();
        let mut audio_count = 0usize;
        for entry in entries.flatten() {
            let path = entry.path();
            let Ok(meta) = entry.metadata() else {
                continue;
            };
            if meta.is_dir() {
                children.push(path);
                continue;
            }
            if !meta.is_file() {
                continue;
            }
            let ext = path
                .extension()
                .and_then(|e| e.to_str())
                .map(|e| e.to_ascii_lowercase());
            match ext.as_deref() {
                Some("m3u" | "m3u8") => m3us.push(path),
                Some("mp3" | "m4b" | "opus" | "ogg" | "flac") => audio_count += 1,
                _ => {}
            }
        }
        for child in children {
            stack.push(child);
        }

        if !m3us.is_empty() || audio_count >= 2 {
            seen_dirs += 1;
            if seen_dirs > cap_dirs {
                break;
            }
        }

        m3us.sort();
        let mut built = None;
        for m3u in &m3us {
            if let Ok(bundle) = from_m3u_dir(&dir, m3u) {
                built = Some(bundle);
                break;
            }
        }
        if built.is_none() && audio_count >= 2 {
            built = from_part_heuristic(&dir).ok();
        }
        if let Some((doc, title, author)) = built {
            let consumed: HashSet<PathBuf> = doc
                .tracks
                .iter()
                .filter_map(|t| PathBuf::from(&doc.base).join(&t.file).canonicalize().ok())
                .collect();
            out.push((doc, title, author, consumed));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_words_of_radiance_style_m3u() {
        let text = r#"#EXTM3U
#EXTINF:4002,Brandon Sanderson - Words of Radiance 01
Brandon Sanderson - Words of Radiance 01 (43).mp3
#EXTINF:4014,Brandon Sanderson - Words of Radiance 02
Brandon Sanderson - Words of Radiance 02 (43).mp3
#EXTINF:4172,Brandon Sanderson - Words of Radiance 03
subdir/Brandon Sanderson - Words of Radiance 03 (43).mp3
"#;
        let entries = parse_m3u(text);
        assert_eq!(entries.len(), 3);
        assert_eq!(entries[0].duration_sec, Some(4002));
        assert_eq!(
            entries[0].title.as_deref(),
            Some("Brandon Sanderson - Words of Radiance 01")
        );
        assert_eq!(
            entries[0].file,
            "Brandon Sanderson - Words of Radiance 01 (43).mp3"
        );
        // Basename only even if playlist had a subdir prefix.
        assert_eq!(
            entries[2].file,
            "Brandon Sanderson - Words of Radiance 03 (43).mp3"
        );
    }

    #[test]
    fn part_index_total_parses_sanderson_names() {
        assert_eq!(
            part_index_total("Brandon Sanderson - Words of Radiance 01 (43).mp3"),
            Some((1, 43))
        );
        assert_eq!(
            part_index_total("Brandon Sanderson - Words of Radiance 43 (43).mp3"),
            Some((43, 43))
        );
        assert_eq!(part_index_total("chapter.mp3"), None);
    }

    #[test]
    fn part_index_total_parses_bindery_part_nn() {
        assert_eq!(
            part_index_total("Edgedancer - Brandon Sanderson - Part 01.mp3"),
            Some((1, 0))
        );
        assert_eq!(
            part_index_total("Edgedancer - Brandon Sanderson - Part 6.mp3"),
            Some((6, 0))
        );
        assert_eq!(part_index_total("Edgedancer - Brandon Sanderson.mp3"), None);
        assert_eq!(
            strip_part_suffix("Edgedancer - Brandon Sanderson - Part 01"),
            "Edgedancer - Brandon Sanderson"
        );
    }

    #[test]
    fn from_part_heuristic_groups_bindery_part_nn() {
        let temp = tempfile::tempdir().unwrap();
        let dir = temp.path();
        let mp3 = {
            let mut b = vec![0xff, 0xfb, 0x90, 0x00];
            b.extend(std::iter::repeat_n(0u8, 64));
            b
        };
        for i in 1..=3 {
            std::fs::write(
                dir.join(format!("Edgedancer - Brandon Sanderson - Part {i:02}.mp3")),
                &mp3,
            )
            .unwrap();
        }
        let (doc, _title, _author) = from_part_heuristic(dir).unwrap();
        assert_eq!(doc.tracks.len(), 3);
        assert_eq!(
            doc.tracks[0].file,
            "Edgedancer - Brandon Sanderson - Part 01.mp3"
        );
        assert_eq!(
            doc.tracks[2].file,
            "Edgedancer - Brandon Sanderson - Part 03.mp3"
        );
    }

    #[test]
    fn title_author_split() {
        let (title, author) = title_author_from_stem("Edgedancer - Brandon Sanderson");
        assert_eq!(title, "Edgedancer");
        assert_eq!(author, "Brandon Sanderson");
        // Last ` - ` is author so dashed titles keep their prefix.
        let (title, author) = title_author_from_stem("Something - Subtitle - Brandon Sanderson");
        assert_eq!(title, "Something - Subtitle");
        assert_eq!(author, "Brandon Sanderson");
    }
}
