#!/bin/sh
# Bind-mount /data ownership fix, ensure MMS CTC model cache, then shelf-server.
set -eu

if [ "$(id -u)" -eq 0 ]; then
    data="${SHELF_DATA:-/data}"
    mkdir -p "$data"
    owner=$(stat -c %u "$data")
    group=$(stat -c %g "$data")
    # Docker creates a missing host folder as root, which uid 10001 cannot write.
    if [ "$owner" -eq 0 ]; then
        chown shelf:shelf "$data"
        owner=10001
        group=10001
    fi
    # shortcut: files already inside a root-owned directory stay root-owned, chown -R if a pre-seeded database must be writable
    exec setpriv --reuid="$owner" --regid="$group" --clear-groups --inh-caps=-all -- "$0" "$@"
fi

data="${SHELF_DATA:-/data}"
mkdir -p "$data/files" "$data/ghost-story/models"
export HOME="$data"

models_dir="${SHELF_MMS_MODEL_DIR:-$data/ghost-story/models}"
package_dir="$models_dir/onnx-community/mms-300m-1130-forced-aligner-ONNX"
onnx="$package_dir/onnx/model.onnx"
vocab="$package_dir/vocab.json"
export SHELF_MMS_MODEL_DIR="${SHELF_MMS_MODEL_DIR:-$models_dir}"

hf_base="https://huggingface.co/onnx-community/mms-300m-1130-forced-aligner-ONNX/resolve/main"

if [ ! -f "$onnx" ] || [ ! -f "$vocab" ]; then
    echo "shelf: installing MMS CTC model into $package_dir" >&2
    mkdir -p "$package_dir/onnx"
    curl -fL --retry 3 --retry-delay 2 -o "$vocab" "$hf_base/vocab.json"
    curl -fL --retry 3 --retry-delay 2 -o "$onnx.partial" "$hf_base/onnx/model.onnx"
    mv "$onnx.partial" "$onnx"
    if [ ! -f "$onnx" ] || [ ! -f "$vocab" ]; then
        echo "shelf: MMS model install left $package_dir incomplete" >&2
        exit 1
    fi
fi

echo "shelf: CTC emit via in-process Rust MMS (model $package_dir)"
exec /usr/local/bin/shelf-server "$@"
