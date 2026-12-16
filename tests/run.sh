#!/usr/bin/env bash
# Runs the Canvas tests with the standalone Luau CLI.
# Get it from https://github.com/luau-lang/luau/releases and put `luau` on
# PATH, or point LUAU at the binary.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
luau="${LUAU:-luau}"
out="$(mktemp -d)/canvas_test.luau"
{
  cat "$here/mock_roblox.luau"
  echo
  echo "function LoadCanvas()"
  cat "$here/../Canvas.lua"
  echo
  echo "end"
  cat "$here/canvas.spec.luau"
} > "$out"
"$luau" "$out"
