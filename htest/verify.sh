#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
O=$(realpath -m "${1:-build/verify}")
rm -rf "$O"
mkdir -p "$O"

bits="${2:-8}"
wmode_str="${3:-sram}"
wmode=1
[ "$wmode_str" = "rom" ] && wmode=0

python3 sw/whisper_quant.py --out "$O" --bits "$bits"
verilator --binary --assert -Wall -Wno-DECLFILENAME   -GQUANT_BITS=$bits -GWEIGHT_MODE=$wmode -Mdir "$O/obj" --top-module whisper_tb   rtl/whisper_core.sv htest/whisper_tb.sv
(cd "$O" && ./obj/Vwhisper_tb) | tee "$O/verify.log"
grep -q '^PASS whisper:' "$O/verify.log"
