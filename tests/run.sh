#!/usr/bin/env bash
# Runs the Canvas tests with the standalone Luau CLI.
# Get it from https://github.com/luau-lang/luau/releases and put `luau` on
# PATH, or point LUAU at the binary.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
luau="${LUAU:-luau}"
work="$(mktemp -d)"

build() { # build <spec file> <output>
  {
    cat "$here/mock_roblox.luau"
    echo
    echo "function LoadCanvas()"
    cat "$here/../Canvas.lua"
    echo
    echo "end"
    echo "function RunTestIndicators()"
    cat "$here/../Examples/TestIndicators.lua"
    echo
    echo "end"
    cat "$1"
  } > "$2"
}

build "$here/canvas.spec.luau" "$work/canvas.luau"
build "$here/indicators.smoke.luau" "$work/indicators.luau"
"$luau" "$work/canvas.luau"
echo
"$luau" "$work/indicators.luau"
