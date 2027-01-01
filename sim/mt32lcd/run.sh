#!/usr/bin/env bash
# Run tb_mt32_lcd under Icarus Verilog (SE30_PLAN.md 15.6). 0 on "==== PASS"; +PLANT must FAIL.
set -u
cd "$(dirname "$0")"
IVERILOG=${IVERILOG:-/c/iverilog/bin}
mkdir -p out
"$IVERILOG/iverilog.exe" -g2005-sv -o out/tb.vvp tb_mt32_lcd.v ../../rtl/mt32_lcd_overlay.v || exit 1
"$IVERILOG/vvp.exe" -n out/tb.vvp "$@" | tee run.log
grep -q '^==== PASS' run.log
