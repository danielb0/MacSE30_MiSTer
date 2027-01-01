#!/usr/bin/env bash
# Run tb_midi under Icarus Verilog - the virtual MIDI interface on the SCC,
# programmed as the Apple MIDI Driver does (SE30_PLAN.md 15.4).  Exit status
# is the verdict: 0 on "==== PASS".  ./run.sh +PLANT must FAIL.
set -u
cd "$(dirname "$0")"
IVERILOG=${IVERILOG:-/c/iverilog/bin}
mkdir -p out
"$IVERILOG/iverilog.exe" -g2005-sv -o out/tb.vvp tb_midi.v ../../rtl/midi_iface.v ../../rtl/se30_scc.v ../../rtl/se30_scc_chan.v || exit 1
"$IVERILOG/vvp.exe" -n out/tb.vvp "$@" | tee run.log
grep -q '^==== PASS' run.log
