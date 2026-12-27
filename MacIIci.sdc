derive_pll_clocks
derive_clock_uncertainty

# The IIci's constraints (SE30_PLAN.md "THE MacIIci TOP AND ITS SDRAM").
# MacSE30.sdc's reasoning holds throughout; this file states the IIci's
# clocks.  rtl/pll_iici, one 1200 MHz VCO:
#   general[0] clk_sys 50 MHz      general[1] clk_mem 100 MHz
#   general[2] clk_sdc 100 +2.50   general[3] clk_capa 100 +1.667 (capture A)
#   general[4] clk_capb 100 +0.3125 (capture B)
#   general[5] clk_k 25 MHz (the CPU)
#   general[6] clk_vid 57.14 MHz (the RBV's video)
# The IIsi (MacIIsi.qsf) shares this file: clk_sys 40, clk_mem and its copies 80 (clk_sdc +4.167),
# clk_k 20 MHz.
# clk_sys, clk_k and clk_mem are related and timed exactly; nothing between
# them is relaxed except the SDRAM controller's inputs below.  Timing is met only when
# it is met at every corner (MacIIci.qsf: TIMEQUEST_MULTICORNER_ANALYSIS).

set pll_out {emu|pll|pll_inst|altera_pll_i|general[%d].gpll~PLL_OUTPUT_COUNTER|divclk}

# ----------------------------------------------------------------------------
# clk_sys -> clk_mem.  rtl/iici_sdram.v takes every input from clk_sys (and
# from the wrapper's clk_k registers, which move at clk_sys edges) only at
# sample_en: the clk_mem edge that IS the next clk_sys edge, 20 ns after the
# launch - the request's fresh path to the pins' registers included.  The one
# exception is phi itself, which finds that edge: one clk_mem period.
# ----------------------------------------------------------------------------
set iici_in [remove_from_collection [get_keepers {*|iici_sdram:sdram|*}] [get_keepers {*|iici_sdram:sdram|phi_q}]]
set_multicycle_path -setup -end 2 -from [get_clocks [list [format $pll_out 0] [format $pll_out 5]]] -to $iici_in
set_multicycle_path -hold  -end 1 -from [get_clocks [list [format $pll_out 0] [format $pll_out 5]]] -to $iici_in

# ----------------------------------------------------------------------------
# The SDRAM's pins (MacSE30.sdc's derivation at 100 MHz, CL2).
# SDRAM_CLK is the inverted clk_sdc.  Read data: tAC(CL2) 6.0 ns + 0.5 ns of
# trace max; tOH 2.5 min.  Commands and write data:
# tIS/tDS 1.5 + 0.5, tIH/tDH 0.8.
# ----------------------------------------------------------------------------
create_generated_clock -name sdram_clk -invert \
  -source [get_pins [format $pll_out 2]] \
  [get_ports {SDRAM_CLK}]

set_input_delay  -clock sdram_clk -max 6.5 [get_ports {SDRAM_DQ[*]}]
set_input_delay  -clock sdram_clk -min 2.5 [get_ports {SDRAM_DQ[*]}]

# The read capture (dq_q in the I/O cell, on capture A or B through a clock
# control block, chosen by the training): as MacSE30.sdc, cut for the
# compile flow and timed by scripts/sta_corners_iici.tcl when it sets
# iici_time_capture - the reading is that at every corner at least ONE of
# the two captures meets, never both.  The phases are PROVISIONAL (the
# controller's header).  sdram_clk's launch is 7.5 ns after our edge; A
# (clk_mem + 1.667) and B (+ 0.3125) both take the word on their SECOND
# edge after it.  The default hold check one edge earlier is the next
# word's, as MacSE30.sdc explains.
if {[info exists ::iici_time_capture]} {
  # (by destination CLOCK: set_multicycle_path has no -to_clock, and the
  # only paths sdram_clk launches into these two clocks are the captures)
  set_multicycle_path -setup -end 2 -from [get_clocks {sdram_clk}] -to [get_clocks [format $pll_out 3]]
  set_multicycle_path -setup -end 2 -from [get_clocks {sdram_clk}] -to [get_clocks [format $pll_out 4]]
} else {
  set_false_path -from [get_clocks {sdram_clk}] -to [get_keepers {*|iici_sdram:sdram|dq_q[*]}]
}
set_clock_groups -exclusive \
  -group [get_clocks [format $pll_out 3]] \
  -group [get_clocks [format $pll_out 4]]

# dq_q -> dq_r: the I/O cell's capture register to the fabric, on capture A
# 8.33 ns less 2.3 of clock skew for up to 5.5 ns of route.  Compile 7's
# fitter left two bits 0.34 short while the next hop (dq_r -> its consumers)
# had 2.4 ns to spare.  For the FITTER only, ask 1 ns more of this hop so it
# places dq_r by the pins' side; the analysis keeps the true relationship.
if {[info exists ::TimeQuestInfo(nameofexecutable)] && $::TimeQuestInfo(nameofexecutable) eq "quartus_fit"} {
  set_max_delay -from [get_keepers {*|iici_sdram:sdram|dq_q[*]}] -to [get_keepers {*|iici_sdram:sdram|dq_r[*]}] 7.0
  # clk_sys <-> clk_k: the wrapper's kk_* registers take clk_sys registers, and are taken by them, on a
  # common edge, some with no logic between (din_r <-> kk_din, cyc_fc -> kk_ffc): their hold is the two clock
  # trees' skew, and a full device left some short (probes5: 4-36 ps; probes6: 0.2-0.4 ns).  For the FITTER
  # only, 0.3 ns of minimum delay on the crossings into and out of kk_* - not between the clocks as a whole.
  set CK_SYS [get_clocks {emu|pll|pll_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}]
  set_min_delay -from $CK_SYS -to [get_registers {*|tg68k:cpu|kk_*}] 0.3
  set_min_delay -from [get_registers {*|tg68k:cpu|kk_*}] -to $CK_SYS 0.3
  # the kernel's opcode address into the pace's p_pc, taken at the phi1 edge the kernel's clock shares
  # (0.02-0.09 ns short with the cache card's RAMs placed)
  set_min_delay -from [get_registers {*|tg68k:cpu|TG68KdotC_Kernel:kernel|opcode_pc[*]}] -to $CK_SYS 0.3
  # (NOT 0.5 on kk_* with the bus registers kb_* added: that build's router ran 50 minutes without ending,
  # 2026-11-15 - killed.  The crossings it was for have no hold relationship: below.)
  # ... and the same for the SDRAM controller's request samplers (x*_ registers, clk_mem, taking clk_sys
  # registers on a shared edge): build probes7 left mdu v_base[14] -> xv_addr[14] 0.18-0.35 ns short
  set_min_delay -from $CK_SYS -to [get_registers {*|iici_sdram:sdram|x*}] 0.3
}

# sdram v_rdata / v_ack -> mdu vid_data / vid_ld: no hold relationship.  The controller lets a video long (and
# its acknowledge) leave only on its clock BETWEEN clk_sys edges (iici_sdram.v: the buffer is popped under
# !sample_en, and v_hold brings the next pop and the acknowledge's fall two clk_mem clocks later, between edges
# again), so neither register moves on an edge the MDU samples it at: 10 ns either side.  Until 2026-11-18
# nothing forbade a long from beginning on a shared edge (the benches never saw one); the fitter's 0.3 ns guide left
# v_rdata[25] 0.16-0.31 ns short in build cache2 and v_rdata[30] 0.36 ns short in cache13.  (sim: the VRD watch.)
set_false_path -hold -from [get_registers {*|iici_sdram:sdram|v_rdata[*] *|iici_sdram:sdram|v_ack}] -to [get_registers {*|iici_mdu:mdu|vid_data[*] *|iici_mdu:mdu|vid_ld}]

# mdu v_base -> sdram xv_addr: no hold relationship.  v_base moves only on the clk_sys edge that raises
# v_req (iici_mdu.v, v_start), and xv_addr loads only on a clk_mem edge that samples v_req high (iici_sdram.v:
# v_req && !vq).  On the edge they share, the sampler still sees v_req low (v_req's own crossing is analysed
# and met), so xv_addr's enable is off while v_base moves; it loads a clk_mem clock later, v_base long still.
# The fitter's 0.3 ns guide (above) left bit 10 0.16-0.33 ns short in the build of 2026-11-15 (probes13).
set_false_path -hold -from [get_registers {*|iici_mdu:mdu|v_base[*]}] -to [get_registers {*|iici_sdram:sdram|xv_addr[*]}]

# mdu q_* -> sdram xm_*: no hold relationship.  q_* load only on a clk_sys edge with mem_start && blocked
# (iici_mdu.v), where m_req = (mem_start && !blocked) || q_go is low (q_go pulses from m_hold, set on that same
# edge), so xm_*'s enable (iici_sdram.v: m_req && !mq) is off while q_* move; q_go rises a clk_sys clock later
# and xm_* take q_* then.  The 0.3 ns guide (above) left q_addr[19] -> xm_addr[19] 1 ps short at fast -40C
# (build cache4, 2026-11-16).
set_false_path -hold -from [get_registers {*|iici_mdu:mdu|q_*}] -to [get_registers {*|iici_sdram:sdram|xm_*}]

# the wrapper's kk_din -> din_r: no hold relationship.  kk_din moves at clk_k's rising edges, which are the
# phi1 edges of clk_sys; din_r takes it at phi2 edges only (tg68k.v, S5), 20 ns later.  The fitter's guide
# left bit 19 0.13-0.25 ns short in the first builds with the cache card.
set_false_path -hold -from [get_registers {*|tg68k:cpu|kk_din[*]}] -to [get_registers {*|tg68k:cpu|din_r[*]}]

# the cache card's data RAMs (their read address, clk_sys) -> the wrapper's kk_din (clk_k): no hold relationship.
# kk_din takes the card's long at the clk_k edge that ends a hit (s == 2, tg68k.v); on that edge the RAMs read
# again, at the same entry - the kernel's address cannot move before it sees the acknowledge kk_din and kk_dsack
# carry from this edge, and a walker's index bits are its descriptor's - and no data write lands there (a fill
# lands at a phi2 edge).  So the RAMs' output does not change on the edge kk_din samples it.  The merged tree's
# first IIci build (merge2, 2026-12-19) left xc_d3 -> kk_din[25/26/28] 0.16-0.30 ns short through the 0.3 ns guide
# (0.86 ns of clock skew).  sim: tg68k.v g_xchold watches every hit (sim/iici_vid CACHE=7, XHPLANT=1 its test).
set_false_path -hold -from [get_keepers {*|tg68k:cpu|altsyncram:g_xc.xc_d*}] -to [get_registers {*|tg68k:cpu|kk_din[*]}]

# the bus registers kb_* -> the MDU's held request q_*: no hold relationship.  kb_* move at clk_k's rising
# edges (phi1); q_* load on mem_start, which has ECS in it, and ECS is kb_ecs && phi2 (tg68k.v): phi2 edges
# only.  The first build with the cache card left kb_dout -> q_wdata 0.14-0.32 ns short.
set_false_path -hold -from [get_registers {*|tg68k:cpu|kb_*}] -to [get_registers {*|iici_mdu:mdu|q_*}]

# the Model option's register iixx_on (MacIIci.sv) -> everything it switches (the CPU's pace, the MDU's FAST
# memory, the 68882's times, the SWIM's races): no timing relationship.  It loads only while machine_reset_n
# holds the machine in reset (Reset & Apply), and its receivers are still in reset for clocks after it settles;
# it never moves while the machine runs.  Without this its muxes would take margin from the MDU's and the
# APU's tightest paths for an edge that never happens.  (*: the fitter's duplicates.)
set_false_path -from [get_registers {*|iixx_on*}]

set SDRAM_OUT [get_ports {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQ[*] SDRAM_DQMH SDRAM_DQML SDRAM_nCAS SDRAM_nRAS SDRAM_nWE SDRAM_nCS SDRAM_CKE}]
set_output_delay -clock sdram_clk -max  2.0 $SDRAM_OUT
set_output_delay -clock sdram_clk -min -0.8 $SDRAM_OUT

# ----------------------------------------------------------------------------
# The 68882's APU: two clk_sys for its datapath (MacSE30.sdc; ce = phi2 here,
# still one microinstruction every two clk_sys).
# ----------------------------------------------------------------------------
set fpu_apu  [get_keepers {*|se30_fpu_apu:apu|*}]
set fpu_p0   [get_keepers {*|se30_fpu_apu:apu|altsyncram:urom_rtl_0|* *|se30_fpu_apu:apu|altsyncram:entry_rtl_0|* *|se30_fpu_apu:apu|ua[*] *|se30_fpu_apu:apu|abort_l}]
set fpu_apu1 [remove_from_collection $fpu_apu $fpu_p0]
set_multicycle_path -setup -end 2 -from $fpu_apu1 -to $fpu_apu1
set_multicycle_path -hold  -end 1 -from $fpu_apu1 -to $fpu_apu1

# ----------------------------------------------------------------------------
# clk_vid: the RBV's video side and CLK_VIDEO.  Every crossing with clk_sys
# is built for unrelated clocks (rtl/iici_rbv.v CROSSINGS: the Gray-coded
# FIFO, the frame handshake, the dual-clock CLUT, two flip-flops for the
# quasi-static settings), and the framework's video side runs on it: so,
# as the IIcx card's dot clock (MacSE30.sdc, KNOWN ISSUES 24), asynchronous
# to every other clock.
# ----------------------------------------------------------------------------
set_clock_groups -asynchronous -group [get_clocks [format $pll_out 6]]
