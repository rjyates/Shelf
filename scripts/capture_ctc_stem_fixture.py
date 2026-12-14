#!/usr/bin/env python3
"""Capture a ghost-story STEM golden for the M14 emit harness.

Requires a healthy Compose stack (in-image ghost-story on loopback).
Default audio: samples/align-smoke/Lamp_and_Rain.mp3 (~18s, redistributable).

Writes:
  samples/align-smoke/ctc-emit/<stem>.stem
  samples/align-smoke/ctc-emit/<stem>.emit.json
"""
from __future__ import annotations

import argparse
import hashlib
import json
import struct
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_AUDIO = ROOT / "samples" / "align-smoke" / "Lamp_and_Rain.mp3"
OUT_DIR = ROOT / "samples" / "align-smoke" / "ctc-emit"
CONTAINER_AUDIO = "/tmp/shelf-ctc-fixture.mp3"
CONTAINER_STEM = "/tmp/shelf-ctc-fixture.stem"
KEY = "shelf-internal"
BASE = "http://127.0.0.1:8765"


def run(cmd: list[str], **kwargs) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, check=True, text=True, capture_output=True, **kwargs)


def compose_exec(script: str) -> str:
    cp = run(
        ["docker", "compose", "exec", "-T", "shelf", "sh", "-c", script],
        cwd=ROOT,
    )
    return cp.stdout


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def decode_header(blob: bytes) -> dict:
    if blob[:4] != b"STEM":
        raise SystemExit("not a STEM file")
    version = struct.unpack_from("<H", blob, 4)[0]
    encoding = struct.unpack_from("<H", blob, 6)[0]
    vocab_size = struct.unpack_from("<I", blob, 8)[0]
    num_frames = struct.unpack_from("<I", blob, 12)[0]
    blank = struct.unpack_from("<I", blob, 16)[0]
    sec_per_chunk = struct.unpack_from("<d", blob, 20)[0]
    frames_per_chunk = struct.unpack_from("<I", blob, 28)[0]
    sec_per_frame = struct.unpack_from("<d", blob, 32)[0]
    frames_offset = struct.unpack_from("<I", blob, 40)[0]
    start = end = 0.0
    tok = topk = 0
    if version >= 3:
        start = struct.unpack_from("<f", blob, 44)[0]
        end = struct.unpack_from("<f", blob, 48)[0]
        tok = struct.unpack_from("<H", blob, 52)[0]
        topk = struct.unpack_from("<H", blob, 54)[0]
    vocab = {}
    o = 60 if version >= 3 else 44
    while o + 6 <= frames_offset:
        idx = struct.unpack_from("<I", blob, o)[0]
        ln = struct.unpack_from("<H", blob, o + 4)[0]
        if o + 6 + ln > frames_offset:
            break
        token = blob[o + 6 : o + 6 + ln].decode("utf-8", "replace")
        vocab[token] = idx
        o += 6 + ln
    return {
        "version": version,
        "encoding": "dense" if encoding == 1 else "sparse",
        "encoding_id": encoding,
        "vocab_size": vocab_size,
        "num_frames": num_frames,
        "blank_index": blank,
        "seconds_per_chunk": sec_per_chunk,
        "frames_per_chunk": frames_per_chunk,
        "seconds_per_frame": sec_per_frame,
        "frames_offset": frames_offset,
        "start_offset_seconds": start,
        "end_offset_seconds": end,
        "tokenizer_kind": tok,
        "top_k": topk,
        "vocab": dict(sorted(vocab.items(), key=lambda kv: kv[1])),
    }


def emit_inside_container(audio_sha: str) -> dict:
    # Upload + job + download STEM; print a single JSON line with job result + ok.
    script = f"""
set -eu
KEY={KEY}
BASE={BASE}
AUDIO={CONTAINER_AUDIO}
STEM={CONTAINER_STEM}
SHA={audio_sha}
code=$(curl -s -o /dev/null -w '%{{http_code}}' -H "Authorization: Bearer $KEY" -X HEAD "$BASE/v1/files/$SHA" || true)
if [ "$code" != "200" ]; then
  curl -sf -H "Authorization: Bearer $KEY" -X PUT "$BASE/v1/files/$SHA?ext=.mp3" --data-binary @"$AUDIO" >/dev/null
fi
JOB=$(curl -sf -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' \
  -d '{{"file":"'$SHA'"}}' "$BASE/v1/emissions/jobs")
JOB_ID=$(printf '%s' "$JOB" | sed -n 's/.*"id":"\\([^"]*\\)".*/\\1/p')
REV=0
for i in $(seq 1 180); do
  RESP=$(curl -sf -H "Authorization: Bearer $KEY" \
    "$BASE/v1/emissions/jobs/$JOB_ID?wait=25&revision=$REV")
  STATE=$(printf '%s' "$RESP" | sed -n 's/.*"state":"\\([^"]*\\)".*/\\1/p')
  REV=$(printf '%s' "$RESP" | sed -n 's/.*"revision":\\([0-9]*\\).*/\\1/p')
  if [ "$STATE" = "done" ]; then
    EMSHA=$(printf '%s' "$RESP" | sed -n 's/.*"sha256":"\\([^"]*\\)".*/\\1/p')
    curl -sf -H "Authorization: Bearer $KEY" "$BASE/v1/files/$EMSHA" -o "$STEM"
    curl -sf -H "Authorization: Bearer $KEY" -X DELETE "$BASE/v1/emissions/jobs/$JOB_ID" >/dev/null || true
    printf '%s\n' "$RESP"
    exit 0
  fi
  if [ "$STATE" = "failed" ]; then
    printf '%s\n' "$RESP" >&2
    exit 1
  fi
done
echo TIMEOUT >&2
exit 1
"""
    out = compose_exec(script)
    # Last non-empty line is the done job JSON.
    lines = [ln for ln in out.splitlines() if ln.strip()]
    if not lines:
        raise SystemExit("empty emit response")
    return json.loads(lines[-1])


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument(
        "--audio",
        type=Path,
        default=DEFAULT_AUDIO,
        help="host path to mp3 (default: Lamp_and_Rain)",
    )
    args = ap.parse_args()
    audio: Path = args.audio.resolve()
    if not audio.is_file():
        print(f"missing audio: {audio}", file=sys.stderr)
        return 1

    # Capabilities probe
    try:
        caps = compose_exec(
            f'curl -sf -H "Authorization: Bearer {KEY}" {BASE}/v1/capabilities'
        ).strip()
        print(f"capabilities: {caps}")
    except subprocess.CalledProcessError as e:
        print(e.stderr or e.stdout or e, file=sys.stderr)
        print("Compose shelf + ghost-story not ready", file=sys.stderr)
        return 1

    run(
        ["docker", "compose", "cp", str(audio), f"shelf:{CONTAINER_AUDIO}"],
        cwd=ROOT,
    )
    audio_sha = sha256_file(audio)
    print(f"audio_sha={audio_sha}")
    job = emit_inside_container(audio_sha)
    run(
        ["docker", "compose", "cp", f"shelf:{CONTAINER_STEM}", str(OUT_DIR / "_tmp.stem")],
        cwd=ROOT,
    )

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    stem_name = f"{audio.stem}.stem"
    stem_path = OUT_DIR / stem_name
    tmp = OUT_DIR / "_tmp.stem"
    blob = tmp.read_bytes()
    tmp.replace(stem_path)

    header = decode_header(blob)
    result = job.get("result") or {}
    meta = {
        "source": "@storyteller-platform/ghost-story@0.3.4",
        "captured_via": "ghost-story serve /v1/emissions/jobs",
        "device": ((result.get("run") or {}).get("device")),
        "audio": str(audio.relative_to(ROOT)),
        "audio_sha256": audio_sha,
        "audio_bytes": audio.stat().st_size,
        "stem_file": stem_name,
        "stem_sha256": hashlib.sha256(blob).hexdigest(),
        "stem_bytes": len(blob),
        "job_result": {
            "run": result.get("run"),
            "range": result.get("range"),
        },
        "expected_header": {k: v for k, v in header.items() if k != "vocab"},
        "vocab": header["vocab"],
        "notes": [
            "Redistributable TTS fixture (see samples/align-smoke/README.md).",
            "Regenerate with: python3 scripts/capture_ctc_stem_fixture.py",
            "Rust CTC emit must match header contract + f16 frame tolerance.",
        ],
    }
    meta_path = OUT_DIR / f"{audio.stem}.emit.json"
    meta_path.write_text(json.dumps(meta, indent=2) + "\n")
    print(f"wrote {stem_path} ({len(blob)} bytes)")
    print(f"wrote {meta_path}")
    print(
        f"header: v{header['version']} {header['encoding']} "
        f"frames={header['num_frames']} classes={header['vocab_size']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
