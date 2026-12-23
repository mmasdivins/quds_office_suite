#!/usr/bin/env bash
# Install the pinned CrispEmbed runtime before signing the app.
set -euo pipefail

app="$1"
cache="$2"
version=0.17.19
digest=48565f5a6edf4480ac8ff2061c16ca6971550f19943a13d1cc9265cebb3c2af0
asset="crispembed-macos-arm64.tar.gz"
frameworks="$app/Contents/Frameworks"
notices="$app/Contents/Resources/crispembed-ocr-licenses"
helper="$app/Contents/Helpers/CrispOfficeOCR"
tool="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$cache" "$frameworks" "$notices" "$(dirname "$helper")"
archive="$cache/$asset"
valid() { printf '%s  %s\n' "$digest" "$1" | shasum -a 256 -c --status; }
if ! [[ -f "$archive" ]] || ! valid "$archive"; then
  partial="$(mktemp "$cache/download.XXXXXX")"
  trap 'rm -f "$partial"' EXIT
  curl -fsSL --retry 3 -o "$partial" \
    "https://github.com/CrispStrobe/CrispEmbed/releases/download/v$version/$asset"
  valid "$partial"
  mv -f "$partial" "$archive"
fi

libraries=(libcrispembed.dylib libggml.dylib libggml-base.dylib libggml-cpu.dylib libggml-blas.dylib libggml-metal.dylib)
licenses=(LICENSE Apache-2.0.txt NOTICE.marker NOTICE.sheenbidi NOTICE.teleocr SheenBidi-LICENSE.txt)
for name in "${libraries[@]}"; do
  tar -xOf "$archive" "./$name" >"$frameworks/$name"
  chmod 755 "$frameworks/$name"
done
for name in "${licenses[@]}"; do
  tar -xOf "$archive" "./$name" >"$notices/$name"
done
headers="$(mktemp -d "$cache/headers.XXXXXX")"
trap 'rm -rf "$headers"' EXIT
tar -xOf "$archive" ./include/crispembed.h >"$headers/crispembed.h"
for source in MailLineOcr MailRtlText; do
  xcrun clang++ -O2 -std=c++17 -target arm64-apple-macos13.0 -I "$headers" \
    -c "$tool/$source.cpp" -o "$headers/$source.o"
done
xcrun swiftc -O -target arm64-apple-macos13.0 -DMAIL_OCR_HELPER \
  "$tool/../macos/Runner/MailOcrProcess.swift" \
  "$tool/../macos/Runner/MailOcrWorker.swift" "$tool/../macos/Runner/PdfOcrTable.swift" \
  "$tool/MailOcrHelperMain.swift" \
  "$headers/MailLineOcr.o" "$headers/MailRtlText.o" \
  -L "$frameworks" -lcrispembed -lc++ \
  -Xlinker -rpath -Xlinker '@loader_path/../Frameworks' -o "$helper"
