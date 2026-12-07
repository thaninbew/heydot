#!/bin/bash
set -euo pipefail
# Usage: Scripts/fetch-vendor.sh [DIR]. DIR defaults to this repo's Vendor; an app using the WakeEngine product
# passes its own folder and links from DIR/sherpa-onnx-v1.13.8-osx-arm64-static-no-tts-lib/lib.
[[ $(uname -m) == arm64 ]] || { echo 'HeyDot vendor requires arm64 macOS' >&2; exit 1; }
if [[ $# -gt 0 ]]; then mkdir -p "$1"; vendor=$(cd "$1" && pwd); fi
cd "$(dirname "$0")/.."
vendor=${vendor:-$PWD/Vendor}
mkdir -p "$vendor"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fetch() {
  local url=$1 sha=$2 dest=$3
  curl --fail --location --retry 3 "$url" -o "$work/archive.tar.bz2"
  echo "$sha  $work/archive.tar.bz2" | shasum -a 256 --check
  mkdir -p "$dest"
  tar -xjf "$work/archive.tar.bz2" -C "$dest"
}
# SHA recorded from the official k2-fsa release asset, first verified download 2026-11-14.
release=sherpa-onnx-v1.13.8-osx-arm64-static-no-tts-lib
if [[ ! -f $vendor/$release/lib/libsherpa-onnx-c-api.a ]]; then
  fetch "https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.13.8/$release.tar.bz2" \
    3d7f9b8a496694af13d9802c33b8133231e397bdef302f543d19468765e83136 "$vendor"
fi
source Scripts/model-files.sh
if ! has_model_files "$vendor/models/$MODEL"; then
  fetch "https://github.com/k2-fsa/sherpa-onnx/releases/download/kws-models/$MODEL.tar.bz2" \
    f170013b4716e41b62b9bfd809687c207cef798ef9bc6534d524e17af9b6561a "$work/models"
  has_model_files "$work/models/$MODEL"
  mkdir -p "$vendor/models/$MODEL"
  cp -R "$work/models/$MODEL/." "$vendor/models/$MODEL/"
fi
