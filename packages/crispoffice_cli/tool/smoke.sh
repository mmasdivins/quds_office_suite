#!/usr/bin/env bash
# Smoke-tests a compiled crispoffice binary: the document contract, a create →
# extract round trip, a conversion, error exit codes, the MCP handshake, and
# the startup and extraction times from the plan (200 ms, 1 s).
set -euo pipefail
bin=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

ms() { python3 -c 'import time; print(int(time.time() * 1000))' 2>/dev/null || date +%s%3N; }
fail() { echo "::error::$*"; exit 1; }

"$bin" --json doc version | tee version.json
grep -q '"contract":"crispoffice-doc/1"' version.json || fail "wrong contract"

# Startup: the best of five runs of `doc version`.
best=999999
for _ in 1 2 3 4 5; do
  start=$(ms); "$bin" --json doc version >/dev/null; end=$(ms)
  ((end - start < best)) && best=$((end - start))
done
echo "startup: ${best} ms"
((best < 200)) || echo "::warning::startup took ${best} ms (target 200 ms)"

# A 20-page document from markdown.
{
  for chapter in $(seq 1 20); do
    echo "# Chapter $chapter"
    echo
    for paragraph in $(seq 1 12); do
      echo "Paragraph $paragraph of chapter $chapter has **bold** and *italic* words, enough text to fill a line or two on the page."
      echo
    done
    echo "| Item | Value |"
    echo "| --- | --- |"
    echo "| a | $chapter |"
    echo
  done
} >long.md
"$bin" --json doc create -o long.docx --from-markdown long.md >create.json
grep -q '"ok":true' create.json || { cat create.json; fail "create failed"; }

start=$(ms)
"$bin" --json doc extract long.docx >extract.json
end=$(ms)
echo "extract: $((end - start)) ms"
grep -q 'Chapter 20' extract.json || fail "extract lost text"
((end - start < 1000)) || echo "::warning::extract took $((end - start)) ms (target 1 s)"

"$bin" --json doc convert long.docx -o long.pdf >convert.json || { cat convert.json; fail "convert failed"; }
"$bin" --json doc info long.pdf | grep -q '"kind":"pdf"' || fail "no PDF"
"$bin" --json doc pdf-page long.pdf --page 1 --max-chars 120 >page.json
grep -q '"page":1' page.json || fail "PDF page is missing"
grep -q 'Chapter 1' page.json || fail "PDF page text is missing"

set +e
"$bin" --json doc info missing.docx >missing.json; code=$?
set -e
((code == 66)) || fail "missing file exited $code, not 66"
grep -q '"code":"not_found"' missing.json || fail "no not_found envelope"

printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"smoke","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"office_info","arguments":{"path":"long.docx"}}}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"office_pdf_page","arguments":{"path":"long.pdf","page":1,"maxChars":120}}}' \
  | "$bin" mcp --root . >mcp.jsonl 2>/dev/null
grep -q '"kind":"docx"' mcp.jsonl || { cat mcp.jsonl; fail "MCP call failed"; }
grep -q '"page":1' mcp.jsonl || { cat mcp.jsonl; fail "MCP PDF page call failed"; }
echo "smoke test passed"
