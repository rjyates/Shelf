//! In-process MMS CTC STEM emit (ghost-story Wav2Vec2 ONNX path).
//!
//! Ports `@storyteller-platform/ghost-story` 0.3.4 `emission/{CtcEmission,Wav2Vec2Onnx}`:
//! 16 kHz mono → zero-mean/unit-var normalize → ONNX logits → log-softmax → dense STEM v3.
//! Production Combine uses this via `CtcEmitClient::emit_file` (M14 slice 4).

use std::collections::HashMap;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use ort::session::Session;
use ort::value::Tensor;
use serde_json::Value;

use super::ctc::{EmissionTimings, Emissions};
use super::stem::{emissions_max_abs_diff, encode_dense_stem_v3, stem_header_matches_mms_golden};

/// Ghost-story `CTC_MODEL_FAMILY_INFO.mms.chunkSeconds`.
pub const MMS_CHUNK_SECONDS: u32 = 25;
/// Product of MMS `conv_stride` (5×2⁶) → 20 ms frames.
pub const MMS_SAMPLES_PER_FRAME: usize = 320;
/// Wav2Vec2 receptive-field floor from MMS `conv_kernel`/`conv_stride`.
pub const MMS_MIN_SAMPLES: usize = 401;
pub const MMS_SAMPLE_RATE: u32 = 16_000;
pub const MMS_START_OFFSET_SECONDS: f64 = -0.04;
pub const MMS_END_OFFSET_SECONDS: f64 = 0.04;
pub const MMS_SECONDS_PER_FRAME: f64 = 0.02;
/// HF Wav2Vec2FeatureExtractor epsilon.
const NORM_EPS: f64 = 1e-7;
/// ORT vs transformers.js f16-store tolerance for Lamp golden.
/// Observed max abs ~0.03125 (1 f16 ULP near |logit|≈2); SHA will not match byte-for-byte.
pub const LAMP_EMIT_MAX_ABS: f32 = 0.04;

const DEFAULT_MODEL_SUBDIR: &str = "onnx-community/mms-300m-1130-forced-aligner-ONNX";

/// Resolved paths for one installed MMS ONNX package directory.
#[derive(Debug, Clone)]
pub struct MmsModelPaths {
    pub package_dir: PathBuf,
    pub onnx: PathBuf,
    pub vocab: PathBuf,
}

impl MmsModelPaths {
    /// `package_dir` is the HF cache folder that contains `onnx/model.onnx` + `vocab.json`.
    pub fn from_package_dir(package_dir: impl AsRef<Path>) -> Result<Self, String> {
        let package_dir = package_dir.as_ref().to_path_buf();
        let onnx = package_dir.join("onnx/model.onnx");
        let vocab = package_dir.join("vocab.json");
        if !onnx.is_file() {
            return Err(format!("MMS ONNX missing at {}", onnx.display()));
        }
        if !vocab.is_file() {
            return Err(format!("MMS vocab missing at {}", vocab.display()));
        }
        Ok(Self {
            package_dir,
            onnx,
            vocab,
        })
    }

    /// Resolve under a ghost-story models root (`…/models`) or an explicit package dir.
    pub fn resolve(model_root_or_package: impl AsRef<Path>) -> Result<Self, String> {
        let root = model_root_or_package.as_ref();
        let direct = Self::from_package_dir(root);
        if direct.is_ok() {
            return direct;
        }
        Self::from_package_dir(root.join(DEFAULT_MODEL_SUBDIR))
    }
}

/// Load character vocab (`token → index`) from MMS `vocab.json`.
pub fn load_mms_vocab(path: impl AsRef<Path>) -> Result<HashMap<String, i32>, String> {
    let text = std::fs::read_to_string(path.as_ref()).map_err(|e| e.to_string())?;
    let value: Value = serde_json::from_str(&text).map_err(|e| e.to_string())?;
    let obj = value
        .as_object()
        .ok_or_else(|| "vocab.json root must be an object".to_string())?;
    let mut vocab = HashMap::with_capacity(obj.len());
    for (tok, idx) in obj {
        let i = idx
            .as_i64()
            .ok_or_else(|| format!("vocab entry {tok} is not an integer"))? as i32;
        vocab.insert(tok.clone(), i);
    }
    Ok(vocab)
}

fn ffmpeg_bin() -> PathBuf {
    std::env::var_os("SHELF_AAX_FFMPEG")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("ffmpeg"))
}

/// Decode any ffmpeg-readable audio to mono f32le @ 16 kHz (ghost-story `readAudioAsFloat32`).
pub fn read_audio_f32_mono_16k(audio: impl AsRef<Path>) -> Result<Vec<f32>, String> {
    let audio = audio.as_ref();
    let mut child = Command::new(ffmpeg_bin())
        .args([
            "-v",
            "error",
            "-i",
            audio.to_str().ok_or("bad audio path")?,
            "-f",
            "f32le",
            "-ac",
            "1",
            "-ar",
            "16000",
            "-",
        ])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("ffmpeg missing or failed to start: {e}"))?;
    let mut raw = Vec::new();
    child
        .stdout
        .as_mut()
        .ok_or_else(|| "ffmpeg stdout missing".to_string())?
        .read_to_end(&mut raw)
        .map_err(|e| e.to_string())?;
    let status = child.wait().map_err(|e| e.to_string())?;
    if !status.success() {
        return Err(format!(
            "ffmpeg could not decode {} to f32le 16k mono",
            audio.display()
        ));
    }
    if raw.len() % 4 != 0 {
        return Err(format!(
            "ffmpeg PCM length {} is not a multiple of 4",
            raw.len()
        ));
    }
    let mut samples = Vec::with_capacity(raw.len() / 4);
    for chunk in raw.as_chunks::<4>().0 {
        samples.push(f32::from_le_bytes(*chunk));
    }
    Ok(samples)
}

/// HF Wav2Vec2FeatureExtractor: `(x - mean) / sqrt(var + eps)` with population variance.
pub fn normalize_waveform(samples: &[f32]) -> Vec<f32> {
    if samples.is_empty() {
        return Vec::new();
    }
    let n = samples.len() as f64;
    let mean = samples.iter().map(|&x| f64::from(x)).sum::<f64>() / n;
    let var = samples
        .iter()
        .map(|&x| {
            let d = f64::from(x) - mean;
            d * d
        })
        .sum::<f64>()
        / n;
    let denom = (var + NORM_EPS).sqrt();
    samples
        .iter()
        .map(|&x| ((f64::from(x) - mean) / denom) as f32)
        .collect()
}

fn log_softmax_row(row: &[f32], out: &mut [f32]) {
    debug_assert_eq!(row.len(), out.len());
    let mut max = f32::NEG_INFINITY;
    for &v in row {
        if v > max {
            max = v;
        }
    }
    let mut sum = 0.0f32;
    for &v in row {
        sum += (v - max).exp();
    }
    let log_sum = sum.ln();
    for (i, &v) in row.iter().enumerate() {
        out[i] = (v - max) - log_sum;
    }
}

/// Run MMS ONNX over PCM samples and return dense log-softmax emissions + chunk timing.
pub fn emit_mms_emissions(
    samples: &[f32],
    paths: &MmsModelPaths,
) -> Result<(Emissions, EmissionTimings, HashMap<String, i32>, i32), String> {
    let vocab = load_mms_vocab(&paths.vocab)?;
    let classes = vocab.len();
    if classes == 0 {
        return Err("MMS vocab is empty".into());
    }
    let blank_index = *vocab
        .get("<blank>")
        .ok_or_else(|| "MMS vocab missing <blank>".to_string())?;

    let chunk_samples = (MMS_SAMPLE_RATE * MMS_CHUNK_SECONDS) as usize;
    let mut chunks: Vec<&[f32]> = Vec::new();
    let mut offset = 0usize;
    while offset < samples.len() {
        let end = (offset + chunk_samples).min(samples.len());
        let chunk = &samples[offset..end];
        if chunk.len() >= MMS_MIN_SAMPLES {
            chunks.push(chunk);
        }
        offset = end;
    }
    if chunks.is_empty() {
        return Err("Failed to process empty audio source".into());
    }

    let env = ort::init()
        .with_name("shelf-mms-ctc")
        .build()
        .map_err(|e| format!("ort env: {e}"))?;
    let mut session = Session::builder(&env)
        .map_err(|e| format!("ort session builder: {e}"))?
        .commit_from_file(&paths.onnx)
        .map_err(|e| format!("ort load {}: {e}", paths.onnx.display()))?;

    let mut values: Vec<f32> = Vec::new();
    let mut total_frames = 0usize;
    let mut frames_per_chunk: Option<usize> = None;
    let mut seconds_per_chunk: Option<f64> = None;
    let mut row_buf = vec![0.0f32; classes];

    for chunk in &chunks {
        let normalized = normalize_waveform(chunk);
        let input = Tensor::from_array(([1usize, normalized.len()], normalized))
            .map_err(|e| format!("ort tensor: {e}"))?;
        let outputs = session
            .run(ort::inputs!["input_values" => input])
            .map_err(|e| format!("ort run: {e}"))?;
        let (shape, logits) = outputs["logits"]
            .try_extract_tensor::<f32>()
            .map_err(|e| format!("ort logits: {e}"))?;
        if shape.len() != 3 || shape[0] != 1 {
            return Err(format!("unexpected logits shape {shape:?}"));
        }
        let frames = shape[1] as usize;
        let out_classes = shape[2] as usize;
        if out_classes != classes {
            return Err(format!(
                "logits classes {out_classes} != vocab size {classes}"
            ));
        }
        values.reserve(frames * classes);
        for f in 0..frames {
            let row = &logits[f * classes..(f + 1) * classes];
            log_softmax_row(row, &mut row_buf);
            values.extend_from_slice(&row_buf);
        }
        total_frames += frames;
        if frames_per_chunk.is_none() {
            frames_per_chunk = Some(frames);
            seconds_per_chunk = Some(chunk.len() as f64 / f64::from(MMS_SAMPLE_RATE));
        }
    }

    let frames_per_chunk = frames_per_chunk.expect("chunk");
    let seconds_per_chunk = seconds_per_chunk.expect("chunk");
    let timings = EmissionTimings {
        seconds_per_chunk,
        seconds_per_frame: MMS_SECONDS_PER_FRAME,
        frames_per_chunk,
        start_offset_seconds: MMS_START_OFFSET_SECONDS,
        end_offset_seconds: MMS_END_OFFSET_SECONDS,
    };
    let emissions = Emissions {
        values,
        frames: total_frames,
        classes,
    };
    Ok((emissions, timings, vocab, blank_index))
}

/// Emit a dense STEM v3 byte buffer for `audio` using the MMS ONNX package.
pub fn emit_mms_stem_bytes(
    audio: impl AsRef<Path>,
    paths: &MmsModelPaths,
) -> Result<Vec<u8>, String> {
    let samples = read_audio_f32_mono_16k(audio)?;
    let (emissions, timings, vocab, blank_index) = emit_mms_emissions(&samples, paths)?;
    encode_dense_stem_v3(
        &vocab,
        blank_index,
        &emissions.values,
        emissions.frames,
        emissions.classes,
        &timings,
    )
}

/// Write STEM beside the audio path (or `out`) using MMS ONNX emit.
pub fn emit_mms_stem_file(
    audio: impl AsRef<Path>,
    paths: &MmsModelPaths,
    out: Option<&Path>,
) -> Result<PathBuf, String> {
    let audio = audio.as_ref();
    let stem_path = match out {
        Some(p) => p.to_path_buf(),
        None => audio.with_extension("stem"),
    };
    let bytes = emit_mms_stem_bytes(audio, paths)?;
    if let Some(parent) = stem_path.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    std::fs::write(&stem_path, bytes).map_err(|e| e.to_string())?;
    Ok(stem_path)
}

/// Prefer `SHELF_MMS_MODEL_DIR`, else `$SHELF_DATA/ghost-story/models`, else repo `data/…`.
pub fn default_mms_model_paths() -> Result<MmsModelPaths, String> {
    if let Ok(explicit) = std::env::var("SHELF_MMS_MODEL_DIR") {
        return MmsModelPaths::resolve(explicit);
    }
    // Compose/image use SHELF_DATA; SHELF_DATA_DIR kept as alias.
    for key in ["SHELF_DATA", "SHELF_DATA_DIR"] {
        if let Ok(data) = std::env::var(key) {
            let under = PathBuf::from(data).join("ghost-story/models");
            if let Ok(p) = MmsModelPaths::resolve(&under) {
                return Ok(p);
            }
        }
    }
    let repo = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../data/ghost-story/models");
    MmsModelPaths::resolve(repo)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::align::stem::decode_stem_bytes;

    #[test]
    fn normalize_zero_mean_unit_var() {
        let x = [1.0f32, 2.0, 3.0, 4.0];
        let y = normalize_waveform(&x);
        let mean: f32 = y.iter().sum::<f32>() / y.len() as f32;
        assert!(mean.abs() < 1e-5);
        let var: f32 = y.iter().map(|v| v * v).sum::<f32>() / y.len() as f32;
        assert!((var - 1.0).abs() < 1e-4);
    }

    #[test]
    fn log_softmax_sums_to_one_in_exp() {
        let row = [1.0f32, 2.0, 3.0];
        let mut out = [0.0f32; 3];
        log_softmax_row(&row, &mut out);
        let sum: f32 = out.iter().map(|v| v.exp()).sum();
        assert!((sum - 1.0).abs() < 1e-5);
    }

    fn lamp_audio() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../samples/align-smoke/Lamp_and_Rain.mp3")
    }

    fn lamp_golden_stem() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../samples/align-smoke/ctc-emit/Lamp_and_Rain.stem")
    }

    /// Requires local MMS ONNX (~1.2GB under data/ghost-story/models). Skips in CI without model.
    #[test]
    fn rust_mms_emit_matches_lamp_golden_within_f16_tol() {
        let paths = match default_mms_model_paths() {
            Ok(p) => p,
            Err(e) => {
                eprintln!("skip rust MMS emit golden: {e}");
                return;
            }
        };
        let audio = lamp_audio();
        let golden = lamp_golden_stem();
        assert!(audio.is_file(), "missing {}", audio.display());
        assert!(golden.is_file(), "missing {}", golden.display());

        let ours = emit_mms_stem_bytes(&audio, &paths).expect("emit");
        let (header, emissions) = decode_stem_bytes(&ours).expect("decode ours");
        stem_header_matches_mms_golden(&header).expect("mms header");

        let golden_bytes = std::fs::read(&golden).unwrap();
        let (g_header, g_emissions) = decode_stem_bytes(&golden_bytes).expect("decode golden");
        assert_eq!(header.num_frames, g_header.num_frames);
        assert_eq!(header.classes, g_header.classes);
        assert!(
            (header.timings.seconds_per_chunk - g_header.timings.seconds_per_chunk).abs() < 1e-9
        );
        assert_eq!(
            header.timings.frames_per_chunk,
            g_header.timings.frames_per_chunk
        );

        let max = emissions_max_abs_diff(&emissions, &g_emissions).expect("shape");
        assert!(
            max <= LAMP_EMIT_MAX_ABS,
            "max abs diff {max} exceeds f16 tolerance {}",
            LAMP_EMIT_MAX_ABS
        );
    }
}
