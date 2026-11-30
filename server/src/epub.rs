use super::*;
use axum::{body::to_bytes, extract::Request};
use rust_embed::RustEmbed;
use std::io::{Cursor, Write};

/// Built Book Orbit EPUB reader (AGPL-3.0-only). See web/orbit-reader/vendor/bookorbit/ATTRIBUTION.md.
#[derive(RustEmbed)]
#[folder = "$CARGO_MANIFEST_DIR/../web/orbit-reader/dist"]
struct OrbitReaderAssets;

fn orbit_reader_csp() -> header::HeaderValue {
    // Foliate: blob iframes + MO audio object URLs; Vue inline styles; EmbedPDF Pdfium wasm/worker.
    // media-src must allow blob: — default-src 'none' would block Speech/Media Overlay playback.
    "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' blob: 'unsafe-inline'; img-src 'self' blob: data:; font-src 'self' blob: data:; media-src 'self' blob:; connect-src 'self'; frame-src blob:; worker-src 'self' blob:; frame-ancestors 'self'; base-uri 'none'; form-action 'none'; object-src 'none'"
        .parse()
        .expect("reader CSP")
}

fn orbit_asset_response(path: &str) -> Option<Response> {
    let file = OrbitReaderAssets::get(path)?;
    let mime = mime_guess::from_path(path).first_or_octet_stream();
    let mut response = (
        [(header::CONTENT_TYPE, mime.essence_str())],
        file.data.into_owned(),
    )
        .into_response();
    response
        .headers_mut()
        .insert(header::CONTENT_SECURITY_POLICY, orbit_reader_csp());
    response
        .headers_mut()
        .insert(header::REFERRER_POLICY, "no-referrer".parse().unwrap());
    Some(response)
}

fn reader_shell_response(headers: &HeaderMap) -> ApiResult<Response> {
    let mut response = orbit_asset_response("index.html").ok_or(ApiError(
        StatusCode::INTERNAL_SERVER_ERROR,
        "The Book Orbit reader build is missing. Run npm run build in web/orbit-reader.",
    ))?;
    *response.status_mut() = StatusCode::OK;
    response.headers_mut().insert(
        header::CONTENT_TYPE,
        "text/html; charset=utf-8".parse().unwrap(),
    );
    if let Some(token) = headers
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
    {
        let secure = if std::env::var("SHELF_SECURE_COOKIE").as_deref() == Ok("true") {
            "; Secure"
        } else {
            ""
        };
        let cookie = format!("shelf_session={token}; HttpOnly; SameSite=Strict; Path=/{secure}");
        response
            .headers_mut()
            .insert(header::SET_COOKIE, cookie.parse().map_err(|_| invalid())?);
    }
    Ok(response)
}

static IMPORTS: tokio::sync::Semaphore = tokio::sync::Semaphore::const_new(2);

fn invalid() -> ApiError {
    ApiError(
        StatusCode::BAD_REQUEST,
        "Not a supported book file. Use an unencrypted EPUB, PDF, CBZ, CBR, CB7, DjVu, MP3, M4B, Opus, Ogg, FLAC, or a ZIP of audio tracks.",
    )
}

fn encrypted_archive() -> ApiError {
    ApiError(
        StatusCode::BAD_REQUEST,
        "Encrypted comic archives are not supported. Remove the password and try again.",
    )
}

fn is_pdf(bytes: &[u8]) -> bool {
    bytes.starts_with(b"%PDF")
}

fn is_zip(bytes: &[u8]) -> bool {
    bytes.starts_with(b"PK\x03\x04") || bytes.starts_with(b"PK\x05\x06")
}

/// RAR 1.5+ / RAR 5 signature (`Rar!\x1a\x07` …).
fn is_rar(bytes: &[u8]) -> bool {
    bytes.starts_with(b"Rar!\x1a\x07")
}

/// 7z signature (`7z\xBC\xAF\x27\x1C`).
fn is_7z(bytes: &[u8]) -> bool {
    bytes.starts_with(&[0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c])
}

/// Bundled DjVu (`AT&TFORM` + IFF size + `DJVM`/`DJVU`).
fn is_djvu(bytes: &[u8]) -> bool {
    bytes.len() >= 16
        && bytes.starts_with(b"AT&TFORM")
        && (&bytes[12..16] == b"DJVM" || &bytes[12..16] == b"DJVU")
}

fn is_comic_format(format: &str) -> bool {
    matches!(format, "cbz" | "cbr" | "cb7" | "djvu")
}

fn is_mp3(bytes: &[u8]) -> bool {
    if bytes.len() < 3 {
        return false;
    }
    if bytes.starts_with(b"ID3") {
        return true;
    }
    bytes[0] == 0xff && (bytes[1] & 0xe0) == 0xe0
}

fn is_mp4_ftyp(bytes: &[u8]) -> bool {
    bytes.len() >= 12 && &bytes[4..8] == b"ftyp"
}

fn is_flac(bytes: &[u8]) -> bool {
    bytes.starts_with(b"fLaC")
}

fn is_ogg(bytes: &[u8]) -> bool {
    bytes.starts_with(b"OggS")
}

fn detect_audio(bytes: &[u8], filename: Option<&str>) -> Option<&'static str> {
    let ext = filename
        .and_then(|n| std::path::Path::new(n).extension())
        .and_then(|e| e.to_str())
        .map(|e| e.to_ascii_lowercase());
    if is_mp3(bytes) && matches!(ext.as_deref(), None | Some("mp3")) {
        return Some("mp3");
    }
    if is_mp4_ftyp(bytes) {
        let brand = &bytes[8..12];
        let audiobook_brand = matches!(brand, b"M4B " | b"M4A ");
        if ext.as_deref() == Some("m4b") || (ext.is_none() && audiobook_brand) {
            return Some("m4b");
        }
    }
    if is_flac(bytes) && matches!(ext.as_deref(), None | Some("flac")) {
        return Some("flac");
    }
    if is_ogg(bytes) {
        // Opus is Ogg-framed; prefer .opus when named, else ogg.
        if ext.as_deref() == Some("opus")
            || (ext.is_none() && bytes.windows(8).any(|w| w == b"OpusHead"))
        {
            return Some("opus");
        }
        if matches!(ext.as_deref(), None | Some("ogg") | Some("oga")) {
            return Some("ogg");
        }
    }
    None
}

/// ZIP of audio tracks (not comics / EPUBs).
fn is_audio_zip(bytes: &[u8]) -> bool {
    if !is_zip(bytes) || is_epub_zip(bytes) {
        return false;
    }
    audiobook::audio_zip_track_names(bytes).is_ok() && comic_page_names(bytes).is_err()
}

fn image_mime(path: &str) -> Option<&'static str> {
    let ext = std::path::Path::new(path)
        .extension()
        .and_then(|e| e.to_str())?
        .to_ascii_lowercase();
    match ext.as_str() {
        "jpg" | "jpeg" => Some("image/jpeg"),
        "png" => Some("image/png"),
        "webp" => Some("image/webp"),
        "gif" => Some("image/gif"),
        _ => None,
    }
}

fn is_comic_image_path(path: &str) -> bool {
    let lower = path.replace('\\', "/").to_ascii_lowercase();
    if lower.contains("__macosx/") || lower.split('/').any(|p| p.starts_with('.')) {
        return false;
    }
    image_mime(path).is_some()
}

/// Lexicographic page order (zero-padded names sort correctly).
fn comic_page_names(bytes: &[u8]) -> ApiResult<Vec<String>> {
    let mut archive = zip::ZipArchive::new(Cursor::new(bytes)).map_err(|_| invalid())?;
    if archive.len() > 10_000 {
        return Err(invalid());
    }
    let mut names = Vec::new();
    for index in 0..archive.len() {
        let file = archive.by_index(index).map_err(|_| invalid())?;
        if file.is_dir() || file.is_symlink() || file.enclosed_name().is_none() {
            continue;
        }
        if file.size()
            > file
                .compressed_size()
                .saturating_mul(200)
                .saturating_add(1024 * 1024)
        {
            return Err(ApiError(
                StatusCode::BAD_REQUEST,
                "This archive contains an unusually compressed resource.",
            ));
        }
        let name = file.name().replace('\\', "/");
        if is_comic_image_path(&name) {
            names.push(name);
        }
    }
    names.sort();
    if names.is_empty() {
        return Err(invalid());
    }
    Ok(names)
}

/// Pack image pages into a CBZ-compatible ZIP (lexicographic names).
fn pack_comic_zip(mut pages: Vec<(String, Vec<u8>)>) -> ApiResult<Vec<u8>> {
    pages.sort_by(|a, b| a.0.cmp(&b.0));
    if pages.is_empty() || pages.len() > 10_000 {
        return Err(invalid());
    }
    let mut zip = zip::ZipWriter::new(Cursor::new(Vec::new()));
    let opts =
        zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
    for (name, data) in pages {
        if data.len() > 50 * 1024 * 1024 {
            return Err(invalid());
        }
        zip.start_file(name, opts).map_err(|_| invalid())?;
        zip.write_all(&data).map_err(|_| invalid())?;
    }
    Ok(zip.finish().map_err(|_| invalid())?.into_inner())
}

/// Extract a CBR (RAR of images) into a ZIP of the same pages.
fn cbr_to_zip(bytes: &[u8]) -> ApiResult<Vec<u8>> {
    if bytes.len() > 500 * 1024 * 1024 {
        return Err(invalid());
    }
    let options = rars::ArchiveReadOptions::default()
        .with_max_total_output_bytes(500 * 1024 * 1024)
        .with_max_member_output_bytes(50 * 1024 * 1024);
    let archive = rars::ArchiveReader::read_with_options(bytes, options).map_err(|_| invalid())?;
    let mut wanted: Vec<(String, Vec<u8>)> = Vec::new();
    for member in archive.members() {
        if member.meta.is_directory || member.meta.is_redirection {
            continue;
        }
        if member.meta.is_encrypted {
            return Err(encrypted_archive());
        }
        let name = String::from_utf8_lossy(&member.meta.name).replace('\\', "/");
        if !is_comic_image_path(&name) {
            continue;
        }
        if member.meta.unpacked_size > 50 * 1024 * 1024 {
            return Err(invalid());
        }
        wanted.push((name, member.meta.name.clone()));
    }
    if wanted.len() > 10_000 {
        return Err(invalid());
    }
    let mut pages = Vec::with_capacity(wanted.len());
    for (display, raw_name) in wanted {
        let data = archive
            .read_member_with_options(&raw_name, options)
            .map_err(|_| invalid())?
            .ok_or_else(invalid)?;
        if data.is_empty() {
            continue;
        }
        pages.push((display, data));
    }
    pack_comic_zip(pages)
}

fn sevenz_err(err: sevenz_rust2::Error) -> ApiError {
    match err {
        sevenz_rust2::Error::PasswordRequired | sevenz_rust2::Error::MaybeBadPassword(_) => {
            encrypted_archive()
        }
        other => {
            let msg = other.to_string().to_ascii_lowercase();
            if msg.contains("password") || msg.contains("encrypt") {
                encrypted_archive()
            } else {
                invalid()
            }
        }
    }
}

/// Extract a CB7 (7z of images) into a ZIP of the same pages.
fn cb7_to_zip(bytes: &[u8]) -> ApiResult<Vec<u8>> {
    if bytes.len() > 500 * 1024 * 1024 {
        return Err(invalid());
    }
    let cursor = Cursor::new(bytes);
    let mut archive = sevenz_rust2::ArchiveReader::new(cursor, sevenz_rust2::Password::empty())
        .map_err(sevenz_err)?;
    let mut pages: Vec<(String, Vec<u8>)> = Vec::new();
    let mut too_many = false;
    archive
        .for_each_entries(|entry, reader| {
            if entry.is_directory() {
                return Ok(true);
            }
            let name = entry.name().replace('\\', "/");
            if !is_comic_image_path(&name) {
                return Ok(true);
            }
            if entry.size() > 50 * 1024 * 1024 {
                return Err(sevenz_rust2::Error::Unsupported("page too large".into()));
            }
            let mut data = Vec::new();
            std::io::Read::read_to_end(reader, &mut data)?;
            if !data.is_empty() {
                pages.push((name, data));
            }
            if pages.len() > 10_000 {
                too_many = true;
                return Ok(false);
            }
            Ok(true)
        })
        .map_err(sevenz_err)?;
    if too_many {
        return Err(invalid());
    }
    pack_comic_zip(pages)
}

/// Render a DjVu document to a ZIP of page PNGs.
fn djvu_to_zip(bytes: &[u8]) -> ApiResult<Vec<u8>> {
    if bytes.len() > 200 * 1024 * 1024 {
        return Err(invalid());
    }
    let doc = djvu_rs::Document::from_bytes(bytes.to_vec()).map_err(|_| invalid())?;
    // 150 DPI is the djvu-rs CBZ default — readable without ballooning storage.
    let zip = djvu_rs::cbz::djvu_to_cbz(doc.inner(), &djvu_rs::cbz::CbzOptions::default())
        .map_err(|_| invalid())?;
    // Ensure the export actually contains image pages we can serve.
    let _ = comic_page_names(&zip)?;
    Ok(zip)
}

fn is_epub_zip(bytes: &[u8]) -> bool {
    let Ok(mut archive) = zip::ZipArchive::new(Cursor::new(bytes)) else {
        return false;
    };
    if archive.by_name("META-INF/container.xml").is_ok() {
        return true;
    }
    if let Ok(mut file) = archive.by_name("mimetype") {
        let mut mime = String::new();
        if std::io::Read::read_to_string(&mut file, &mut mime).is_ok()
            && mime.trim() == "application/epub+zip"
        {
            return true;
        }
    }
    false
}

/// Stem of an upload filename (`Report.pdf` → `Report`). Paths and empty stems are ignored.
fn title_from_filename(name: Option<&str>) -> Option<String> {
    let raw = name?.trim();
    if raw.is_empty() {
        return None;
    }
    let base = std::path::Path::new(raw)
        .file_name()
        .and_then(|s| s.to_str())?
        .trim();
    let stem = std::path::Path::new(base)
        .file_stem()
        .and_then(|s| s.to_str())?
        .trim();
    // Filenames often use underscores where a catalogue title wants spaces.
    let title = stem
        .replace('_', " ")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    if title.is_empty() || title.len() > 500 || title.chars().any(char::is_control) {
        return None;
    }
    Some(title)
}

/// Best-effort `/Title` from the PDF info dict; empty when absent or binary-encoded.
fn pdf_title(bytes: &[u8]) -> Option<String> {
    let haystack = &bytes[..bytes.len().min(512 * 1024)];
    let marker = b"/Title";
    let mut i = 0;
    while i + marker.len() < haystack.len() {
        if &haystack[i..i + marker.len()] != marker {
            i += 1;
            continue;
        }
        let mut j = i + marker.len();
        while j < haystack.len() && haystack[j].is_ascii_whitespace() {
            j += 1;
        }
        if j >= haystack.len() || haystack[j] != b'(' {
            i += 1;
            continue;
        }
        j += 1;
        let mut out = String::new();
        while j < haystack.len() {
            match haystack[j] {
                b')' => {
                    let title = out.trim();
                    if !title.is_empty() && title.len() <= 500 {
                        return Some(title.to_owned());
                    }
                    return None;
                }
                b'\\' if j + 1 < haystack.len() => {
                    out.push(haystack[j + 1] as char);
                    j += 2;
                }
                b if b.is_ascii_control() => return None,
                b => {
                    out.push(b as char);
                    j += 1;
                }
            }
            if out.len() > 500 {
                return None;
            }
        }
        return None;
    }
    None
}

fn valid_page_token(position: &str, prefix: &str) -> bool {
    let Some(inner) = position
        .strip_prefix(prefix)
        .and_then(|s| s.strip_suffix(')'))
    else {
        return false;
    };
    !inner.is_empty()
        && inner.bytes().all(|b| b.is_ascii_digit())
        && inner.parse::<u32>().is_ok_and(|n| n >= 1)
}

fn valid_audioms(position: &str) -> bool {
    let Some(inner) = position
        .strip_prefix("audioms(")
        .and_then(|s| s.strip_suffix(')'))
    else {
        return false;
    };
    !inner.is_empty() && inner.bytes().all(|b| b.is_ascii_digit()) && inner.parse::<u64>().is_ok()
}

fn valid_position(position: &str) -> bool {
    if position.len() > 4096 || position.chars().any(char::is_control) {
        return false;
    }
    if position.starts_with("epubcfi(") && position.ends_with(')') {
        return true;
    }
    valid_page_token(position, "pdfpage(")
        || valid_page_token(position, "cbzpage(")
        || valid_audioms(position)
}

fn import_epub(
    tx: &rusqlite::Transaction<'_>,
    user: i64,
    bytes: &[u8],
    digest: &str,
    data_dir: &std::path::Path,
) -> ApiResult<i64> {
    let mut archive = zip::ZipArchive::new(Cursor::new(bytes)).map_err(|_| invalid())?;
    if archive.len() > 4096 {
        return Err(invalid());
    }
    for index in 0..archive.len() {
        let file = archive.by_index(index).map_err(|_| invalid())?;
        if file.size()
            > file
                .compressed_size()
                .saturating_mul(200)
                .saturating_add(1024 * 1024)
        {
            return Err(ApiError(
                StatusCode::BAD_REQUEST,
                "This EPUB contains an unusually compressed resource.",
            ));
        }
        if file.enclosed_name().is_none() || file.is_symlink() {
            return Err(invalid());
        }
    }
    if archive.by_name("META-INF/encryption.xml").is_ok() {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Encrypted EPUB resources are not supported yet.",
        ));
    }
    drop(archive);
    let mut doc = ::epub::doc::EpubDoc::from_reader(Cursor::new(bytes)).map_err(|_| invalid())?;
    let title = doc
        .mdata("title")
        .map(|v| v.value.trim().to_owned())
        .filter(|s| !s.is_empty() && s.len() <= 500)
        .ok_or_else(invalid)?;
    let author = doc
        .mdata("creator")
        .map(|v| v.value.trim().to_owned())
        .unwrap_or_default();
    if author.len() > 300 || doc.spine.is_empty() {
        return Err(invalid());
    }
    let cover = doc.get_cover().and_then(|(data, _)| {
        let mime = if data.starts_with(b"\x89PNG\r\n\x1a\n") {
            "image/png"
        } else if data.starts_with(b"\xff\xd8\xff") {
            "image/jpeg"
        } else {
            return None;
        };
        Some((data, mime))
    });
    tx.execute(
        "INSERT INTO books(user_id,title,author,total_pages) VALUES (?,?,?,1)",
        params![user, title, author],
    )?;
    let id = tx.last_insert_rowid();
    let (content, storage_path) = store_book_bytes(data_dir, digest, "epub", bytes)?;
    tx.execute(
        "INSERT INTO epub_files(book_id,digest,content,cover,cover_mime,format,storage_path) VALUES (?,?,?,?,?,'epub',?)",
        params![
            id,
            digest,
            content,
            cover.as_ref().map(|v| &v.0),
            cover.as_ref().map(|v| v.1),
            storage_path,
        ],
    )?;
    Ok(id)
}

fn import_audio(
    tx: &rusqlite::Transaction<'_>,
    user: i64,
    bytes: &[u8],
    digest: &str,
    filename: Option<&str>,
    format: &str,
    data_dir: &std::path::Path,
) -> ApiResult<i64> {
    if !matches!(format, "mp3" | "m4b" | "opus" | "ogg" | "flac")
        || detect_audio(bytes, filename) != Some(format)
    {
        return Err(invalid());
    }
    let title = title_from_filename(filename).unwrap_or_else(|| "Untitled audiobook".into());
    tx.execute(
        "INSERT INTO books(user_id,title,author,total_pages) VALUES (?,?,?,1)",
        params![user, title, ""],
    )?;
    let id = tx.last_insert_rowid();
    let (content, storage_path) = store_book_bytes(data_dir, digest, format, bytes)?;
    tx.execute(
        "INSERT INTO epub_files(book_id,digest,content,format,storage_path) VALUES (?,?,?,?,?)",
        params![id, digest, content, format, storage_path],
    )?;
    // Cover, embedded chapters, and tag title/author when ffprobe/ffmpeg are available.
    let _ = audio_meta::enrich_audio_book(tx, data_dir, id);
    Ok(id)
}

fn import_aax(
    tx: &rusqlite::Transaction<'_>,
    user: i64,
    bytes: &[u8],
    digest: &str,
    filename: Option<&str>,
    data_dir: &std::path::Path,
) -> ApiResult<i64> {
    if !aax::is_aax(bytes, filename) {
        return Err(invalid());
    }
    let title = title_from_filename(filename).unwrap_or_else(|| "Untitled audiobook".into());
    tx.execute(
        "INSERT INTO books(user_id,title,author,total_pages) VALUES (?,?,?,1)",
        params![user, title, ""],
    )?;
    let id = tx.last_insert_rowid();
    // Keep the original AAX in source; playable M4B fills content after conversion.
    let (source_blob, source_path) = store_book_bytes(data_dir, digest, "aax", bytes)?;
    let empty: Vec<u8> = Vec::new();
    tx.execute(
        "INSERT INTO epub_files(book_id,digest,content,format,source,source_path,conversion_status)
         VALUES (?,?,?,'aax',?,?, 'pending')",
        params![id, digest, empty, source_blob, source_path],
    )?;
    Ok(id)
}

fn import_audio_zip(
    tx: &rusqlite::Transaction<'_>,
    user: i64,
    bytes: &[u8],
    digest: &str,
    filename: Option<&str>,
    data_dir: &std::path::Path,
) -> ApiResult<i64> {
    let tracks = audiobook::audio_zip_track_names(bytes)?;
    let title = title_from_filename(filename).unwrap_or_else(|| "Untitled audiobook".into());
    tx.execute(
        "INSERT INTO books(user_id,title,author,total_pages) VALUES (?,?,?,1)",
        params![user, title, ""],
    )?;
    let id = tx.last_insert_rowid();
    let (content, storage_path) = store_book_bytes(data_dir, digest, "audiozip", bytes)?;
    tx.execute(
        "INSERT INTO epub_files(book_id,digest,content,format,storage_path) VALUES (?,?,?,'audiozip',?)",
        params![id, digest, content, storage_path],
    )?;
    let _ = tracks; // validated above
    Ok(id)
}

fn import_pdf(
    tx: &rusqlite::Transaction<'_>,
    user: i64,
    bytes: &[u8],
    digest: &str,
    filename: Option<&str>,
    data_dir: &std::path::Path,
) -> ApiResult<i64> {
    if bytes.len() < 5 || !is_pdf(bytes) {
        return Err(invalid());
    }
    // Reject obvious encrypted PDFs (Encrypt dict in the trailer / early catalog).
    let probe = &bytes[..bytes.len().min(1024 * 1024)];
    if probe.windows(8).any(|w| w == b"/Encrypt") {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Encrypted PDFs are not supported yet.",
        ));
    }
    let title = pdf_title(bytes)
        .or_else(|| title_from_filename(filename))
        .unwrap_or_else(|| "Untitled PDF".into());
    tx.execute(
        "INSERT INTO books(user_id,title,author,total_pages) VALUES (?,?,?,1)",
        params![user, title, ""],
    )?;
    let id = tx.last_insert_rowid();
    let (content, storage_path) = store_book_bytes(data_dir, digest, "pdf", bytes)?;
    tx.execute(
        "INSERT INTO epub_files(book_id,digest,content,format,storage_path) VALUES (?,?,?,'pdf',?)",
        params![id, digest, content, storage_path],
    )?;
    Ok(id)
}

/// Store a ZIP-of-images comic under `format` (`cbz` / `cbr` / `cb7` / `djvu`).
/// `source` keeps the original upload when content is a converted ZIP.
#[allow(clippy::too_many_arguments)]
fn import_comic_zip(
    tx: &rusqlite::Transaction<'_>,
    user: i64,
    zip_bytes: &[u8],
    digest: &str,
    filename: Option<&str>,
    format: &str,
    source: Option<&[u8]>,
    data_dir: &std::path::Path,
) -> ApiResult<i64> {
    if !is_comic_format(format) || !is_zip(zip_bytes) || is_epub_zip(zip_bytes) {
        return Err(invalid());
    }
    let pages = comic_page_names(zip_bytes)?;
    let mut archive = zip::ZipArchive::new(Cursor::new(zip_bytes)).map_err(|_| invalid())?;
    let cover_name = pages[0].clone();
    let mut cover_file = archive.by_name(&cover_name).map_err(|_| invalid())?;
    let mut cover = Vec::new();
    std::io::Read::read_to_end(&mut cover_file, &mut cover).map_err(|_| invalid())?;
    let cover_mime = image_mime(&cover_name).ok_or_else(invalid)?;
    drop(cover_file);
    let title = title_from_filename(filename).unwrap_or_else(|| "Untitled comic".into());
    tx.execute(
        "INSERT INTO books(user_id,title,author,total_pages) VALUES (?,?,?,1)",
        params![user, title, ""],
    )?;
    let id = tx.last_insert_rowid();
    let (content, storage_path) = store_book_bytes(data_dir, digest, format, zip_bytes)?;
    let (source_blob, source_path) = match source {
        Some(raw) => {
            let (blob, path) =
                store_book_bytes(data_dir, digest, &format!("{format}-source"), raw)?;
            (Some(blob), path)
        }
        None => (None, None),
    };
    tx.execute(
        "INSERT INTO epub_files(book_id,digest,content,cover,cover_mime,format,source,storage_path,source_path) VALUES (?,?,?,?,?,?,?,?,?)",
        params![
            id,
            digest,
            content,
            cover,
            cover_mime,
            format,
            source_blob,
            storage_path,
            source_path
        ],
    )?;
    Ok(id)
}

/// Result of ingesting book bytes into the catalogue (shared by upload + folder scan).
pub(super) struct IngestResult {
    pub id: i64,
    pub duplicate: bool,
    pub convert_id: Option<i64>,
}

/// Format-detect and insert one book; does not spawn AAX conversion (caller does).
pub(super) fn ingest_bytes(
    db: &mut Connection,
    user: i64,
    bytes: &[u8],
    filename: Option<&str>,
    data_dir: &std::path::Path,
) -> ApiResult<IngestResult> {
    let digest = format!("{:x}", Sha256::digest(bytes));
    let tx = db.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
    if let Some(id) = tx
        .query_row(
            "SELECT b.id FROM books b JOIN epub_files f ON f.book_id=b.id WHERE b.user_id=? AND f.digest=?",
            params![user, digest],
            |r| r.get::<_, i64>(0),
        )
        .optional()?
    {
        return Ok(IngestResult {
            id,
            duplicate: true,
            convert_id: None,
        });
    }
    let mut convert_id = None;
    let id = if is_pdf(bytes) {
        import_pdf(&tx, user, bytes, &digest, filename, data_dir)?
    } else if is_rar(bytes) {
        // CBR → ZIP at ingest so page API + Readium CBZ path stay shared.
        let zip = cbr_to_zip(bytes)?;
        import_comic_zip(
            &tx,
            user,
            &zip,
            &digest,
            filename,
            "cbr",
            Some(bytes),
            data_dir,
        )?
    } else if is_7z(bytes) {
        let zip = cb7_to_zip(bytes)?;
        import_comic_zip(
            &tx,
            user,
            &zip,
            &digest,
            filename,
            "cb7",
            Some(bytes),
            data_dir,
        )?
    } else if is_djvu(bytes) {
        let zip = djvu_to_zip(bytes)?;
        import_comic_zip(
            &tx,
            user,
            &zip,
            &digest,
            filename,
            "djvu",
            Some(bytes),
            data_dir,
        )?
    } else if aax::is_aax(bytes, filename) {
        let id = import_aax(&tx, user, bytes, &digest, filename, data_dir)?;
        convert_id = Some(id);
        id
    } else if let Some(audio_format) = detect_audio(bytes, filename) {
        import_audio(&tx, user, bytes, &digest, filename, audio_format, data_dir)?
    } else if is_zip(bytes) && is_audio_zip(bytes) {
        import_audio_zip(&tx, user, bytes, &digest, filename, data_dir)?
    } else if is_zip(bytes) && !is_epub_zip(bytes) {
        import_comic_zip(&tx, user, bytes, &digest, filename, "cbz", None, data_dir)?
    } else {
        import_epub(&tx, user, bytes, &digest, data_dir)?
    };
    if let Some(name) = filename
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .and_then(|raw| {
            std::path::Path::new(raw)
                .file_name()
                .and_then(|s| s.to_str())
                .map(|s| s.trim())
                .filter(|s| !s.is_empty() && s.len() <= 500)
                .map(str::to_owned)
        })
    {
        tx.execute(
            "UPDATE epub_files SET original_filename=? WHERE book_id=?",
            params![name, id],
        )?;
    }
    tx.commit()?;
    // Auto-fetch queue when metadata settings say so (poller picks up within a few seconds).
    let _ = crate::metadata::enqueue_if_eligible(db, user, id);
    Ok(IngestResult {
        id,
        duplicate: false,
        convert_id,
    })
}

pub(super) async fn import(State(state): State<AppState>, request: Request) -> ApiResult<Response> {
    let headers = request.headers().clone();
    let filename = headers
        .get("x-shelf-filename")
        .and_then(|v| v.to_str().ok())
        .map(str::to_owned);
    let user = state.db(move |db| authenticate(db, &headers)).await?;
    let _permit = IMPORTS.try_acquire().map_err(|_| {
        ApiError(
            StatusCode::TOO_MANY_REQUESTS,
            "Another import is running. Try again shortly.",
        )
    })?;
    let bytes = to_bytes(request.into_body(), usize::MAX)
        .await
        .map_err(|_| {
            ApiError(
                StatusCode::BAD_REQUEST,
                "Could not receive the book upload.",
            )
        })?
        .to_vec();
    let data_dir = state.data_dir.clone();
    let result = state
        .db(move |db| ingest_bytes(db, user, &bytes, filename.as_deref(), &data_dir))
        .await?;
    if !result.duplicate {
        crate::metadata::kick(state.clone());
    }
    if let Some(id) = result.convert_id {
        aax::spawn_convert(state, id);
    }
    let status = if result.duplicate {
        StatusCode::OK
    } else {
        StatusCode::CREATED
    };
    Ok((
        status,
        Json(serde_json::json!({"id":result.id,"duplicate":result.duplicate})),
    )
        .into_response())
}

/// Delete one owned book + spilled files (same tables as the DELETE /books/:id handler).
pub(crate) fn delete_owned_book(
    db: &mut Connection,
    user: i64,
    id: i64,
    data_dir: &std::path::Path,
) -> ApiResult<()> {
    let tx = db.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
    let owned: bool = tx.query_row(
        "SELECT EXISTS(SELECT 1 FROM books WHERE id=? AND user_id=?)",
        params![id, user],
        |r| r.get(0),
    )?;
    if !owned {
        return Err(ApiError(StatusCode::NOT_FOUND, "Book not found."));
    }
    let paths: (Option<String>, Option<String>) = tx
        .query_row(
            "SELECT storage_path,source_path FROM epub_files WHERE book_id=?",
            [id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()?
        .unwrap_or((None, None));
    tx.execute(
        "DELETE FROM bookmarks WHERE book_id=? AND user_id=?",
        params![id, user],
    )?;
    tx.execute(
        "DELETE FROM annotations WHERE book_id=? AND user_id=?",
        params![id, user],
    )?;
    tx.execute(
        "DELETE FROM reader_preferences WHERE book_id=? AND user_id=?",
        params![id, user],
    )?;
    tx.execute("DELETE FROM epub_files WHERE book_id=?", [id])?;
    tx.execute(
        "DELETE FROM books WHERE id=? AND user_id=?",
        params![id, user],
    )?;
    tx.commit()?;
    remove_book_file(data_dir, paths.0.as_deref());
    remove_book_file(data_dir, paths.1.as_deref());
    Ok(())
}

pub(super) async fn delete_book(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<i64>,
) -> ApiResult<StatusCode> {
    let data_dir = state.data_dir.clone();
    state
        .db(move |db| {
            let user = authenticate(db, &headers)?;
            delete_owned_book(db, user, id, &data_dir)?;
            Ok(StatusCode::NO_CONTENT)
        })
        .await
}

pub(super) async fn file(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<i64>,
) -> ApiResult<Response> {
    let data_dir = state.data_dir.clone();
    let (inline, storage_path, format) = state
        .db({
            let headers = headers.clone();
            move |db| {
                let user = authenticate(db, &headers)?;
                owned_book_file_row(db, user, id)
            }
        })
        .await?;
    if format == "aax" {
        return Err(ApiError(
            StatusCode::CONFLICT,
            "This audiobook is still converting from AAX.",
        ));
    }
    let (mime, disposition) = book_file_mime(&format);
    // Large spilled books stream from disk — loading 1.5 GiB into RAM OOMs clients.
    if let Some(relative) = storage_path.filter(|p| !p.is_empty()) {
        if relative.contains("..") || PathBuf::from(&relative).is_absolute() {
            return Err(ApiError(
                StatusCode::INTERNAL_SERVER_ERROR,
                "Invalid on-disk book path.",
            ));
        }
        return stream_book_file(
            data_dir.join(relative),
            mime,
            disposition,
            headers.get(header::RANGE),
        )
        .await;
    }
    let mut response = (
        [
            (header::CONTENT_TYPE, mime),
            (header::CONTENT_DISPOSITION, disposition),
        ],
        inline,
    )
        .into_response();
    if audiobook::is_audio_format(&format) {
        response.headers_mut().insert(
            header::ACCEPT_RANGES,
            header::HeaderValue::from_static("bytes"),
        );
    }
    Ok(response)
}

/// Original upload bytes for converted comics (`source`), else same as `/file`.
pub(super) async fn source_file(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<i64>,
) -> ApiResult<Response> {
    let data_dir = state.data_dir.clone();
    state
        .db(move |db| {
            let user = authenticate(db, &headers)?;
            let (inline, storage_path, source, source_path, format): BookFileRow = db
                .query_row(
                    "SELECT f.content,f.storage_path,f.source,f.source_path,f.format FROM epub_files f JOIN books b ON b.id=f.book_id WHERE b.id=? AND b.user_id=?",
                    params![id, user],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
                )
                .optional()?
                .ok_or(ApiError(StatusCode::NOT_FOUND, "Book file not found."))?;
            let content = load_book_bytes(&data_dir, inline, storage_path)?;
            let bytes = if source_path.is_some() || source.as_ref().is_some_and(|s| !s.is_empty()) {
                load_book_bytes(&data_dir, source.unwrap_or_default(), source_path)?
            } else {
                content
            };
            let (mime, disposition) = match format.as_str() {
                "pdf" => ("application/pdf", "attachment; filename=book.pdf"),
                "cbz" => (
                    "application/vnd.comicbook+zip",
                    "attachment; filename=book.cbz",
                ),
                "cbr" => (
                    "application/vnd.comicbook-rar",
                    "attachment; filename=book.cbr",
                ),
                "cb7" => ("application/x-7z-compressed", "attachment; filename=book.cb7"),
                "djvu" => ("image/vnd.djvu", "attachment; filename=book.djvu"),
                "mp3" => ("audio/mpeg", "inline; filename=book.mp3"),
                "m4b" => ("audio/mp4", "inline; filename=book.m4b"),
                "opus" => ("audio/ogg", "inline; filename=book.opus"),
                "ogg" => ("audio/ogg", "inline; filename=book.ogg"),
                "flac" => ("audio/flac", "inline; filename=book.flac"),
                "audiozip" => ("application/zip", "attachment; filename=audiobook.zip"),
                "audiolist" => (
                    "application/vnd.shelf.audiolist+json",
                    "attachment; filename=audiobook.json",
                ),
                "aax" => ("audio/vnd.audible.aax", "attachment; filename=book.aax"),
                _ => ("application/epub+zip", "attachment; filename=book.epub"),
            };
            Ok((
                [
                    (header::CONTENT_TYPE, mime),
                    (header::CONTENT_DISPOSITION, disposition),
                ],
                bytes,
            )
                .into_response())
        })
        .await
}

/// `GET /api/v1/djvu/files/{id}/pages/{page}/text` — embedded TXTz/TXTa text (0-based page).
pub(super) async fn djvu_page_text(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path((id, page)): Path<(i64, u32)>,
) -> ApiResult<Json<serde_json::Value>> {
    let data_dir = state.data_dir.clone();
    state
        .db(move |db| {
            let user = authenticate(db, &headers)?;
            let (inline, storage_path, source, source_path, format): BookFileRow = db
                .query_row(
                    "SELECT f.content,f.storage_path,f.source,f.source_path,f.format FROM epub_files f JOIN books b ON b.id=f.book_id WHERE b.id=? AND b.user_id=?",
                    params![id, user],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
                )
                .optional()?
                .ok_or(ApiError(StatusCode::NOT_FOUND, "Book file not found."))?;
            if format != "djvu" {
                return Err(ApiError(
                    StatusCode::BAD_REQUEST,
                    "Page text is only available for DjVu documents.",
                ));
            }
            let content = load_book_bytes(&data_dir, inline, storage_path)?;
            let bytes = if source_path.is_some() || source.as_ref().is_some_and(|s| !s.is_empty()) {
                load_book_bytes(&data_dir, source.unwrap_or_default(), source_path)?
            } else {
                content
            };
            let doc = djvu_rs::Document::from_bytes(bytes).map_err(|_| invalid())?;
            if page as usize >= doc.page_count() {
                return Err(ApiError(StatusCode::NOT_FOUND, "Page not found."));
            }
            let text = doc
                .page(page as usize)
                .map_err(|_| invalid())?
                .text()
                .map_err(|_| {
                    ApiError(
                        StatusCode::BAD_REQUEST,
                        "Could not read embedded text for this page.",
                    )
                })?
                .unwrap_or_default();
            Ok(Json(serde_json::json!({ "text": text })))
        })
        .await
}

pub(super) async fn cover(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<i64>,
) -> ApiResult<Response> {
    let data_dir = state.data_dir.clone();
    state
        .db(move |db| {
            let user = authenticate(db, &headers)?;
            let owned: bool = db.query_row(
                "SELECT EXISTS(SELECT 1 FROM books WHERE id=? AND user_id=?)",
                params![id, user],
                |r| r.get(0),
            )?;
            if !owned {
                return Err(ApiError(StatusCode::NOT_FOUND, "Cover not found."));
            }
            // Audiobook covers may be extracted lazily from embedded art.
            let _ = audio_meta::enrich_audio_book(db, &data_dir, id);
            let (content, mime) = db
                .query_row(
                    "SELECT f.cover,f.cover_mime FROM epub_files f JOIN books b ON b.id=f.book_id
                     WHERE b.id=? AND b.user_id=? AND f.cover IS NOT NULL",
                    params![id, user],
                    |r| Ok((r.get::<_, Vec<u8>>(0)?, r.get::<_, String>(1)?)),
                )
                .optional()?
                .ok_or(ApiError(StatusCode::NOT_FOUND, "Cover not found."))?;
            Ok(([(header::CONTENT_TYPE, mime)], content).into_response())
        })
        .await
}

/// `GET /books/{id}/pages` → `{ pageCount }` for CBZ (Book Orbit comic reader).
pub(super) async fn comic_page_count(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<i64>,
) -> ApiResult<Json<serde_json::Value>> {
    let data_dir = state.data_dir.clone();
    state
        .db(move |db| {
            let user = authenticate(db, &headers)?;
            let (content, format) = load_owned_book_file(db, &data_dir, user, id)?;
            if !is_comic_format(&format) {
                return Err(ApiError(
                    StatusCode::BAD_REQUEST,
                    "Page images are only available for comic archives.",
                ));
            }
            let page_count = comic_page_names(&content)?.len();
            Ok(Json(serde_json::json!({ "pageCount": page_count })))
        })
        .await
}

/// `GET /books/{id}/pages/{page}` — 0-based page image from a comic ZIP.
pub(super) async fn comic_page(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path((id, page)): Path<(i64, u32)>,
) -> ApiResult<Response> {
    let data_dir = state.data_dir.clone();
    state
        .db(move |db| {
            let user = authenticate(db, &headers)?;
            let (content, format) = load_owned_book_file(db, &data_dir, user, id)?;
            if !is_comic_format(&format) {
                return Err(ApiError(
                    StatusCode::BAD_REQUEST,
                    "Page images are only available for comic archives.",
                ));
            }
            let names = comic_page_names(&content)?;
            let name = names
                .get(page as usize)
                .ok_or(ApiError(StatusCode::NOT_FOUND, "Page not found."))?;
            let mime = image_mime(name).ok_or_else(invalid)?;
            let mut archive = zip::ZipArchive::new(Cursor::new(content)).map_err(|_| invalid())?;
            let mut file = archive
                .by_name(name)
                .map_err(|_| ApiError(StatusCode::NOT_FOUND, "Page not found."))?;
            let mut bytes = Vec::new();
            std::io::Read::read_to_end(&mut file, &mut bytes).map_err(|_| invalid())?;
            Ok(([(header::CONTENT_TYPE, mime)], bytes).into_response())
        })
        .await
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Location {
    position: String,
    percentage: f64,
    #[serde(default)]
    source: Option<String>,
}

pub(super) async fn location(
    State(state): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<i64>,
    Json(value): Json<Location>,
) -> ApiResult<StatusCode> {
    if !valid_position(&value.position)
        || !value.percentage.is_finite()
        || !(0.0..=1.0).contains(&value.percentage)
    {
        return Err(ApiError(
            StatusCode::BAD_REQUEST,
            "Invalid reading position.",
        ));
    }
    state
        .db(move |db| {
            let user = authenticate(db, &headers)?;
            let changed = db.execute(
                "UPDATE epub_files SET position=?,percentage=? WHERE book_id=? AND book_id IN (SELECT id FROM books WHERE user_id=?)",
                params![value.position, value.percentage, id, user],
            )?;
            if changed == 0 {
                return Err(ApiError(StatusCode::NOT_FOUND, "Book file not found."));
            }
            // Natural completion; unfinished/rereading stay until manage marks finished again.
            let source = reading_stats::normalize_source(value.source.as_deref())?;
            let finished = (value.percentage - 1.0).abs() < f64::EPSILON;
            if finished {
                db.execute(
                    "UPDATE books SET reading_status='finished' WHERE id=? AND user_id=?",
                    params![id, user],
                )?;
                reading_stats::record_event(
                    db,
                    user,
                    id,
                    "finished",
                    source,
                    serde_json::json!({ "progression": value.percentage }),
                )?;
            }
            let format: String = db
                .query_row(
                    "SELECT format FROM epub_files WHERE book_id=?",
                    params![id],
                    |r| r.get(0),
                )
                .unwrap_or_else(|_| "epub".into());
            reading_stats::record_progression(
                db,
                user,
                id,
                value.percentage,
                Some(value.position.as_str()),
                &format,
                source,
                None,
            )?;
            // Library cards show the EPUB edition; Read opens the readaloud — mirror.
            mirror_work_text_progress(
                db,
                user,
                id,
                Some(value.position.as_str()),
                Some(value.percentage),
                if finished { Some("finished") } else { None },
            )?;
            Ok(StatusCode::NO_CONTENT)
        })
        .await
}

pub(super) async fn reader(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> ApiResult<Response> {
    let checked = headers.clone();
    state.db(move |db| authenticate(db, &checked)).await?;
    // Book Orbit's Vue reader (history mode). Bearer on the first WebView request becomes an HttpOnly cookie.
    reader_shell_response(&headers)
}

pub(super) async fn reader_path(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> ApiResult<Response> {
    let checked = headers.clone();
    state.db(move |db| authenticate(db, &checked)).await?;
    reader_shell_response(&headers)
}

pub(super) async fn orbit_asset(Path(path): Path<String>) -> Response {
    let trimmed = path.trim_start_matches('/');
    if let Some(response) = orbit_asset_response(trimmed) {
        return response;
    }
    // SPA fallback is only for /reader; assets under /orbit-reader must exist.
    StatusCode::NOT_FOUND.into_response()
}
