// tb_se30_machine.v - the machine from reset, with the real ROM in the
// SDRAM behind our controller (SE30_PLAN.md 3.6 item 3).
//
// WHAT THIS PROVES
//   rtl/se30_machine.v (the kernel, the wrapper, GLUE, the video) with
//   rtl/se30_sdram.v and sim/sdram/sdram_model.v holding the SE/30 ROM at
//   the ROM region, from reset, as the top will run it:
//
//     1. the first bus cycles are the reset vector from ROM through the
//        overlay: a long read at $00000000, one at $00000004, then the
//        first instruction fetch at the PC the ROM's vector names
//        (plan 2.2: $4080002A in the ROM's own table; the wrapper fetches
//        the aligned long)
//     2. every RAM and ROM cycle on the way is the Guide's four C16M
//        clocks, GLUE's refresh-window stall excepted
//     3. no bus error and no halt before the ROM's first I/O access
//     4. the ROM runs to its first I/O access - VIA1's DDRA, plan 4.6 -
//        which is reported (address, FC, direction, cycle number)
//     5. with the VIAs answering (plan 4.9): the ROM clears overlay and
//        RAM appears at $0; it passes its PA0/PA1 strap test; it runs
//        the checksum loop (shortened in the bench's copy, see run.sh);
//        it writes $C0 to VIA2's DDRA and ORA and reads its 128
//        longwords a megabyte apart; it enters the RAM tests - the first
//        RAM writes; no bus error and no halt on the way; the probe
//        deck's PVIA is predicted with the rest.  The run ends in the
//        RAM tests' long loops (the data-bus test at $408036D2, 256
//        passes), with D6 - where the ROM gathers a failure - still 0:
//        no start-up test has failed by then.  Until plan 3.8 item 23
//        the run ended in the boot chime's delay ($40805F48) instead, and
//        that was false: unwritten RAM read X, D6 became X, and the ROM
//        branched past its failed tests (every RAM write was being turned
//        into a read, and MOVEM.L put its second register at A+2).  The
//        model now gives never-written words fixed random contents, as a
//        real chip's power-up state, so a failed test shows as one.
//
//   It is also 1.10's measurement: the Starter Edition's wall clock on the
//   whole machine (run.sh prints it).
//
// CLOCKING
//   clk_sys 31.3344 MHz and clk_mem 94.0032 MHz from one time base, 3:1,
//   and clk_mem's three phase-shifted copies (the chip's clock, the two
//   read captures),
//   as the PLL gives them; phi1/phi2 as MacSE30.sv makes them.  The
//   board's pin delays are sim/sdram/tb_se30_sdram.v's defaults, where
//   they are explained; the read-capture training runs before the machine
//   leaves reset, as on the board.

`timescale 1ns/1ps

module tb_se30_machine;
  // the IIcx build (plan 14.3 step 4): run.sh's IICX=1 sets this; the same
  // ROM, the same checks, the card in slot $9 in place of the 1-bit video
  parameter IICX = 0;
  parameter IIX = 0;                    // the IIcx as a IIx (backlog item 7): run.sh's IIX=1
  // KCLK=1 (run.sh): the kernel on its own clock, clk_k = clk_sys / 2 (tg68k.v
  // CLOCKING; the IIci work), phi from it as MacSE30.sv's SE30_KCLK makes it
  parameter KCLK = 0;
  parameter ROM_AW = 16;               // 17: a 512 KB ROM image (ROM=<the IIci ROM> run.sh)
  localparam MEMLEN = KCLK ? 5 : 4;      // a RAM or ROM cycle's clocks (below, at the meter)
  // the memory (plan 13.6): RAM_SIZE 0-3 = 8/16/32/64 MB, on a MODULE_MB
  // 32/64/128 MB module (64 and 128: 1024-column chips; 128: a second chip
  // on the inverted nCS, as tb_se30_sdram has it)
  parameter RAM_SIZE  = 0;
  parameter MODULE_MB = 32;
  localparam COLS = (MODULE_MB == 32) ? 9 : 10;

  reg clk_mem = 0;
  always #5.319 clk_mem = ~clk_mem;
  reg clk_sys = 0, clk_k = 0;
  always begin #15.957 clk_sys = ~clk_sys; if (clk_sys) clk_k = ~clk_k; end   // one process: no race between the two
  // transport delays (an assign's delay is inertial and would swallow a
  // 5.3 ns pulse behind a delay longer than that)
  reg clk_sdc = 0, clk_capa = 0, clk_capb = 0;
  always @(clk_mem) begin
    clk_sdc  <= #(1.064)  clk_mem;
    clk_capa <= #(10.372) clk_mem;                     // 0.266 ns before the next clk_mem edge
    clk_capb <= #(8.377)  clk_mem;                     // 2.261 ns before
  end
  reg phi_t = 0, tk = 0, tk_q = 0;
  always @(posedge clk_sys) phi_t <= ~phi_t;
  always @(posedge clk_k) tk <= ~tk;
  always @(posedge clk_sys) tk_q <= tk;
  wire phi = KCLK ? (tk ^ tk_q) : phi_t;
  wire phi1 = !phi, phi2 = phi;
  reg sdram_reset_n = 0, reset_n = 0;

  // ------------------------------------------------------------ SDRAM
  wire        ready, cap_sel, mem_start, mem_req, mem_we, mem_ack;
  wire  [1:0] cap_ok;
  wire [24:0] mem_addr;
  wire  [3:0] mem_be;
  wire [31:0] mem_wdata, mem_rdata;
  wire        vr_req, vr_we, vr_ack;      // the IIcx card's upper VRAM (idle in the SE/30)
  wire [22:0] vr_addr;
  wire  [3:0] vr_be;
  wire [31:0] vr_wdata, vr_rdata;
  wire        sd_clk, sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n;
  wire [12:0] sd_addr;
  wire  [1:0] sd_ba, sd_dqm;
  wire [15:0] sd_dq;

  se30_sdram #(.TR_READS_LOG2(5)) sdram (               // 32 reads per capture here; 65,536 on the board
    .clk(clk_mem), .clk_sdc(clk_sdc), .clk_capa(clk_capa), .clk_capb(clk_capb), .phi(phi), .reset_n(sdram_reset_n),
    .ready(ready), .cap_sel(cap_sel), .cap_ok(cap_ok),
    .cpu_start(mem_start), .cpu_req(mem_req), .cpu_we(mem_we), .cpu_addr(mem_addr),
    .cpu_be(mem_be), .cpu_wdata(mem_wdata), .cpu_rdata(mem_rdata), .cpu_ack(mem_ack),
    .dl_req(1'b0), .dl_addr(24'd0), .dl_data(16'd0), .dl_ack(),
    .dk_req(1'b0), .dk_we(1'b0), .dk_addr(24'd0), .dk_wdata(16'd0), .dk_rdata(), .dk_ack(),
    .vr_req(vr_req), .vr_we(vr_we), .vr_addr(vr_addr), .vr_be(vr_be), .vr_wdata(vr_wdata), .vr_rdata(vr_rdata), .vr_ack(vr_ack),
    .raw_req(1'b0), .raw_ctl(64'd0), .raw_addr(24'd0), .raw_chip(1'b0), .raw_ack(), .dbg_dqm_force(1'b0),
    .sd_clk(sd_clk), .sd_cke(sd_cke), .sd_addr(sd_addr), .sd_ba(sd_ba), .sd_dq(sd_dq),
    .sd_dqm(sd_dqm), .sd_cs_n(sd_cs_n), .sd_ras_n(sd_ras_n), .sd_cas_n(sd_cas_n), .sd_we_n(sd_we_n));

  // the board's delays, as sim/sdram/tb_se30_sdram.v models them (its
  // header explains the numbers): the clock and our outputs to the chip's
  // pins, the chip's data to the capture register
  localparam real CLK_TO_PIN = 4.0, OUT_TO_PIN = 4.0, DQ_TO_REG = 2.0;
  wire        sd_clk_chip, cke_c, cs_n_c, ras_n_c, cas_n_c, we_n_c, oe_c;
  wire [12:0] addr_c;
  wire  [1:0] ba_c, dqm_c;
  wire [15:0] dq_out_c, dq_chip;
  assign #(CLK_TO_PIN) sd_clk_chip = sd_clk;
  assign #(OUT_TO_PIN) {cke_c, cs_n_c, ras_n_c, cas_n_c, we_n_c, addr_c, ba_c, dqm_c} =
                       {sd_cke, sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n, sd_addr, sd_ba, sd_dqm};
  assign #(OUT_TO_PIN) oe_c     = sdram.dq_oe;
  assign #(OUT_TO_PIN) dq_out_c = sdram.dq_out;
  assign dq_chip = oe_c ? dq_out_c : 16'hzzzz;
  assign #(DQ_TO_REG) sd_dq = sdram.dq_oe ? 16'hzzzz : dq_chip;

  sdram_model #(.PRELOAD_HEX("rom.hex"), .PRELOAD_WORD(24'hC00000), .FILL_UNWRITTEN(1), .COL_BITS(COLS)) chip (
    .clk(sd_clk_chip), .cke(cke_c), .cs_n(cs_n_c), .ras_n(ras_n_c), .cas_n(cas_n_c), .we_n(we_n_c),
    // the chip's DQM is the A12/A11 traces, as on the MiSTer modules (the
    // controller header's THE MASK); dqm_c, the FPGA's DQM pins, reaches nothing
    .ba(ba_c), .addr(addr_c), .dqm(addr_c[12:11]), .dq(dq_chip));
  wire cs1_n_c = (MODULE_MB == 128) ? !cs_n_c : 1'b1;
  sdram_model #(.FILL_UNWRITTEN(1), .COL_BITS(10)) chip1 (
    .clk(sd_clk_chip), .cke(cke_c), .cs_n(cs1_n_c), .ras_n(ras_n_c), .cas_n(cas_n_c), .we_n(we_n_c),
    .ba(ba_c), .addr(addr_c), .dqm(addr_c[12:11]), .dq(dq_chip));

  // ---------------------------------------------------------- machine
  wire        vidout, hsync_n, vsync_n, hblank, vblank;
  wire [31:0] cpu_addr;
  wire  [2:0] cpu_fc;
  wire  [1:0] dsack_n;
  wire        cpu_as_n, cpu_rw_n, berr, halted, reset_out_n;
  reg         nmi_tb_n = 1'b1;         // phase 3: the interrupt button

  se30_machine #(.DECLROM_HEX("declrom.hex"), .FPU_UCODE("../../rtl/fpu/ucode/"), .KCLK(KCLK), .IICX(IICX), .ROM_AW(ROM_AW)) machine (
    .moof_cells(18'd0), .moof_period(23'd0),
    .moof2_cells(18'd0), .moof2_period(23'd0),
    .dbg_coff(2'b00),
    .clk(clk_sys), .clk_k(clk_k), .phi1(phi1), .phi2(phi2), .reset_n(reset_n), .ram_size(RAM_SIZE[1:0]),
    .mem_start(mem_start), .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
    .mem_be(mem_be), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack),
    .declrom_we(1'b0), .declrom_waddr(13'd0), .declrom_wdata(8'd0),
    .cardrom_we(1'b0), .cardrom_waddr(12'd0), .cardrom_wdata(8'd0), .clk_pix(clk_sys),
    .vr_req(vr_req), .vr_we(vr_we), .vr_addr(vr_addr), .vr_be(vr_be), .vr_wdata(vr_wdata), .vr_rdata(vr_rdata), .vr_ack(vr_ack),
    .vidout(vidout), .hsync_n(hsync_n), .vsync_n(vsync_n), .hblank(hblank), .vblank(vblank),
    .nmi_n(nmi_tb_n), .iix(IIX),
    .pace_en(1'b1),
    .dbg_addr(cpu_addr), .dbg_fc(cpu_fc), .dbg_as_n(cpu_as_n), .dbg_rw_n(cpu_rw_n),
    .dbg_dsack_n(dsack_n), .dbg_berr(berr), .dbg_halted(halted), .reset_out_n(reset_out_n),
    .ps2_key(11'd0), .ps2_mouse(25'd0), .timestamp(33'd0),
    .adb_pm_we(1'b0), .adb_pm_waddr(9'd0), .adb_pm_wdata(12'd0),
    .disk_in(1'b0), .disk_eject(), .disk_cyl(), .trk_cyl(7'h7F), .trk_valid(1'b0),   // no disk (sim/gcrread reads one)
    .trk_addr(), .trk_side(), .trk_bit(1'b0),
    .disk_wprot(1'b1), .disk_hd(1'b0), .trk_we(), .trk_wbit(), .trk_cells(), .arc_done(), .arc_side(), .arc_start(), .arc_end(), .arc_whole(),
    .disk2_in(1'b0), .disk2_eject(), .disk2_cyl(), .trk2_cyl(7'h7F), .trk2_valid(1'b0),   // the external drive: no disk
    .trk2_addr(), .trk2_side(), .trk2_bit(1'b0),
    .disk2_wprot(1'b1), .disk2_hd(1'b0), .trk2_we(), .trk2_wbit(), .trk2_cells(), .arc2_done(), .arc2_side(), .arc2_start(), .arc2_end(), .arc2_whole(),
    .pram_h_we(1'b0), .pram_h_addr(8'd0), .pram_h_wdata(8'd0), .pram_h_raddr(8'd0), .pram_h_rdata(), .pram_wr(),
    .scsi_img_mounted(3'b000), .scsi_img_blocks(32'd0), .scsi_io_lba(), .scsi_io_rd(), .scsi_io_wr(), .scsi_io_blk_cnt(),   // SCSI: no disks
    .scsi_io_ack(3'b000), .scsi_sd_buff_addr(13'd0), .scsi_sd_buff_dout(16'd0), .scsi_sd_buff_din(), .scsi_sd_buff_wr(1'b0),
    .scc_port_in(6'b110_110), .scc_port_out(),
    .dbg_via(), .dbg_regs(), .dbg_exc(), .dbg_swim(), .dbg_swim_vread(), .dbg_adb(), .dbg_rtc(), .dbg_scsi());

  // -------------------------------------------------- the ROM's vector
  reg [15:0] romw [0:262143];
  initial $readmemh("rom.hex", romw);
  wire [31:0] exp_sp = {romw[0], romw[1]};
  wire [31:0] exp_pc = {romw[2], romw[3]};

  // ------------------------------------------------------ cycle logger
  // on phi1 edges, as the system bench meters: a cycle's length is the
  // C16M clocks AS* is seen low, plus one for S0
  localparam NLOG = 32;
  reg [31:0] log_addr [0:NLOG-1];
  reg  [2:0] log_fc   [0:NLOG-1];
  reg        log_rw   [0:NLOG-1];
  reg  [1:0] log_dsack[0:NLOG-1];
  reg [31:0] log_data [0:NLOG-1];      // the bus data at the cycle's end (read: what the CPU took)
  integer    log_len  [0:NLOG-1];
  integer cycles = 0, as_clocks = 0, long_cycles = 0, mem_cycles = 0, berrs = 0, io_cycles = 0;
  reg as_q = 1;
  reg [31:0] c_addr, c_data; reg [2:0] c_fc; reg c_rw; reg [1:0] c_dsack; reg c_berr;
  reg stop = 0;
  integer iack7 = 0, vec7c = 0, post7 = 0;        // phase 3: level-7 acknowledges, frames stacked for vector 31
  reg [31:0] io_addr; reg [2:0] io_fc; reg io_rw; integer io_cycle;
  integer i;

  wire is_io   = (c_fc != 3'd7) && ((c_addr[31:24] == 8'h50) || (c_addr[31:29] >= 3'b011));
  wire is_mem  = (c_fc != 3'd7) && !is_io;

  // phase 2: run on past the first I/O access until the CPU halts or loops
  // (no fetch address it has not fetched before for LOOP_CYCLES cycles),
  // logging the I/O accesses and the last fetch addresses - the prediction
  // for the probe deck on hardware (plan 3.6 item 6)
  localparam LOOP_CYCLES = 3000, NIO = 40, NRING = 16;
  integer    overlay_off = -1, first_ram_wr = -1, ram_writes = 0, ramsiz_wr = -1, via2_c0 = 0;
  reg        seen [0:131071];          // ROM-offset longwords fetched so far
  integer    since_new = 0, io_n = 0, ring_i = 0, berr_first = -1;
  reg [31:0] last_fetch = 0, last_as = 0;
  reg [31:0] io_a [0:NIO-1], io_d [0:NIO-1];
  reg        io_rw_l [0:NIO-1];
  reg  [2:0] io_fc_l [0:NIO-1];
  integer    io_cyc [0:NIO-1];
  reg [31:0] ring [0:NRING-1];
  initial for (i = 0; i < 131072; i = i + 1) seen[i] = 0;
  // +RUNTO's watch: the sizing's entry ($408035A4), its probe ($40803610),
  // D6 and RAMSIZ as they change
  integer    runto = 0, sizing_n = 0, probe_n = 0;
  reg [31:0] stopat = 0;
  initial if (!$value$plusargs("STOPAT=%h", stopat)) stopat = 0;
  reg [31:0] d6_q = 0, d7_q = 0;
  reg        d7_hit = 0;                // the CPU reached the board's failure loop after the sizing
  reg  [1:0] rs_q = 2'b11;
  always @(posedge clk_sys) if (reset_n && runto != 0) begin
    if (machine.dbg_regs[63:32] !== d6_q) begin
      $display("      cycle %0d: D6 %08x -> %08x (last fetch %08x)", cycles, d6_q, machine.dbg_regs[63:32], last_fetch);
      d6_q = machine.dbg_regs[63:32];
    end
    if (machine.dbg_regs[31:0] !== d7_q) begin
      if (sizing_n != 0) $display("      cycle %0d: D7 %08x -> %08x (last fetch %08x)", cycles, d7_q, machine.dbg_regs[31:0], last_fetch);
      d7_q = machine.dbg_regs[31:0];
    end
    if (machine.ramsiz !== rs_q) begin
      $display("      cycle %0d: RAMSIZ %b -> %b", cycles, rs_q, machine.ramsiz); rs_q = machine.ramsiz;
    end
  end
  always @(last_fetch) if (runto != 0) begin
    if (last_fetch == 32'h408035A4) begin sizing_n = sizing_n + 1; $display("      cycle %0d: the sizing entered", cycles); end
    if (last_fetch == 32'h40803610) probe_n = probe_n + 1;
    // where the board sat after the 64 MB failure (PIFA $40803214-$408032A0)
    if (sizing_n != 0 && last_fetch >= 32'h40803200 && last_fetch < 32'h40803300) d7_hit = 1;
    // +STOPAT=<hex>: stop at the first fetch of this address after the sizing
    if (sizing_n != 0 && stopat != 0 && last_fetch == stopat) begin
      d7_hit = 1; $display("      cycle %0d: reached %08x, D6 %08x", cycles, stopat, machine.dbg_regs[63:32]);
    end
  end

  always @(posedge clk_sys) if (phi1 && reset_n) begin
    if (!cpu_as_n) begin
      as_clocks = as_clocks + 1;
      if (dsack_n != 2'b11) begin c_dsack = dsack_n; c_data = c_rw ? machine.cpu_din : machine.cpu_dout; end
      if (berr) c_berr = 1;
    end
    if (!cpu_as_n && as_q) begin
      c_addr = cpu_addr; c_fc = cpu_fc; c_rw = cpu_rw_n; c_dsack = 2'b11; c_berr = 0;
    end
    if (cpu_as_n && !as_q) begin
      if (cycles < NLOG) begin
        log_addr[cycles] = c_addr; log_fc[cycles] = c_fc; log_rw[cycles] = c_rw;
        log_dsack[cycles] = c_dsack; log_len[cycles] = as_clocks + 1; log_data[cycles] = c_data;
      end
      // KCLK (tg68k.v item 7, the IIci timing vehicle): the bus comes out of clk_k
      // registers, the SDRAM starts with AS* instead of a clk ahead on ECS, and a
      // RAM or ROM cycle is five clocks; AS* stays low a clk past the cycle's end,
      // so this sampler now sees the bus error of the ROM's own probe of
      // $58000000 (the kernel takes it in both builds; KTRACE)
      if (is_mem) begin mem_cycles = mem_cycles + 1; if (as_clocks + 1 > MEMLEN) long_cycles = long_cycles + 1; end
      if (c_berr && !(KCLK && c_addr == 32'h58000000)) begin berrs = berrs + 1; if (berr_first < 0) berr_first = cycles; end
      if (is_io && !stop) begin
        io_addr = c_addr; io_fc = c_fc; io_rw = c_rw; io_cycle = cycles; stop = 1;
      end
      // plan 4.9: overlay off, the RAMSIZ prelude, the RAM tests
      if (!machine.overlay && overlay_off < 0) overlay_off = cycles;
      if (is_mem && !c_rw && c_addr[31:30] == 2'b00 && !machine.overlay) begin
        ram_writes = ram_writes + 1; if (first_ram_wr < 0) first_ram_wr = cycles;
      end
      if (is_io && !c_rw && c_addr[23:0] == 24'hF03E00 && ramsiz_wr < 0) ramsiz_wr = cycles;
      if (is_io && !c_rw && (c_addr[23:0] == 24'hF02600 || c_addr[23:0] == 24'hF03E00) && (c_data[31:24] & 8'hC0) == 8'hC0)
        via2_c0 = via2_c0 + 1;
      last_as = c_addr;
      if (c_fc == 3'd7 && c_addr[19:16] == 4'hF && c_addr[3:1] == 3'd7) iack7 = iack7 + 1;
      if (iack7 != 0 && post7 < 4 && c_fc == 3'd5 && !c_rw && c_data[15:0] == 16'h007C) vec7c = vec7c + 1;
      if (iack7 != 0 && post7 < 4) post7 = post7 + 1;
      if (c_fc == 3'd6) begin
        last_fetch = c_addr;
        if (!seen[c_addr[18:2]]) begin seen[c_addr[18:2]] = 1; since_new = 0; end
        else since_new = since_new + 1;
        ring[ring_i] = c_addr; ring_i = (ring_i + 1) % NRING;
      end else since_new = since_new + 1;
      if (is_io && io_n < NIO) begin
        io_a[io_n] = c_addr; io_d[io_n] = c_data; io_rw_l[io_n] = c_rw; io_fc_l[io_n] = c_fc; io_cyc[io_n] = cycles;
        io_n = io_n + 1;
      end
      cycles = cycles + 1;
      as_clocks = 0;
    end
    as_q = cpu_as_n;
  end

  // ----------------------------------------------------------- scoring
  integer pass = 0, fails = 0;
  task check(input cond, input [8*96-1:0] what);
    begin
      if (cond) pass = pass + 1;
      else begin fails = fails + 1; $display("FAIL: %0s", what); end
    end
  endtask

  initial begin
    $display("---- power-up");
    repeat (5) @(posedge clk_mem); #1 sdram_reset_n = 1;
    while (!ready) @(posedge clk_mem);
    $display("      SDRAM ready at %0.1f us; the ROM's vector: SP %08x PC %08x", $realtime / 1000.0, exp_sp, exp_pc);
    repeat (20) @(posedge clk_sys); #1 reset_n = 1;

    $display("---- the ROM from reset");
    while (!stop && !halted && cycles < 20000) @(posedge clk_sys);
    repeat (4) @(posedge clk_sys);

    $display("      %0d bus cycles run; the first %0d:", cycles, (cycles < NLOG) ? cycles : NLOG);
    for (i = 0; i < NLOG && i < cycles; i = i + 1)
      $display("      %3d  %08x  fc %0d  %s  %08x  dsack %b  %0d clocks", i, log_addr[i], log_fc[i],
               log_rw[i] ? "rd" : "wr", log_data[i], log_dsack[i], log_len[i]);

    check(cycles >= 3, "the CPU ran at least three cycles");
    // UM 4.2: "exception vectors are located in supervisor data space, except
    // the reset vector, which is located in supervisor program space"
    check(log_addr[0] == 32'h00000000 && log_rw[0] && log_fc[0] == 3'd6, "cycle 0: the initial SP from $00000000, supervisor program space");
    check(log_addr[1] == 32'h00000004 && log_rw[1] && log_fc[1] == 3'd6, "cycle 1: the initial PC from $00000004");
    check(log_dsack[0] == 2'b00 && log_dsack[1] == 2'b00, "the vector reads are 32-bit port cycles");
    check(log_len[0] == MEMLEN && log_len[1] == MEMLEN, KCLK ? "the vector reads are five clocks (KCLK: the memory starts with AS*)" : "the vector reads are four C16M clocks");
    // the kernel prefetches the long at $8 before it takes the PC - one
    // 4-clock cycle a 68030 does not run (recorded in plan 3.6); the first
    // fetch at the reset PC is then cycle 3
    check((log_addr[2] == {exp_pc[31:2], 2'b00} && log_fc[2] == 3'd6) ||
          (log_addr[2] == 32'h00000008 && log_addr[3] == {exp_pc[31:2], 2'b00} && log_fc[3] == 3'd6),
          "the first fetch is at the ROM's reset PC (aligned long), after at most the kernel's $8 prefetch");
    check(berrs == 0, "no bus error before the first I/O access");
    check(!halted, "the CPU did not halt");
    check(stop, "the ROM reached an I/O access");
    if (stop) $display("      first I/O access: cycle %0d, %s %08x, fc %0d", io_cycle, io_rw ? "read" : "write", io_addr, io_fc);
    $display("      %0d memory cycles, %0d longer than four clocks (the refresh window)", mem_cycles, long_cycles);
    check(long_cycles * 20 < mem_cycles, "fewer than one memory cycle in twenty stalled");

    // ---- phase 2: on with the VIAs, to a long loop (the boot chime's delay)
    $display("---- running on, with the VIAs answering (plan 4.9)");
    while (!halted && since_new < LOOP_CYCLES && cycles < 60000) @(posedge clk_sys);
    // +RUNTO=n (plan 13.6): on past the loop to cycle n, reporting the sizing
    if ($value$plusargs("RUNTO=%d", runto)) begin
      $display("---- on to cycle %0d (+RUNTO)", runto);
      while (!halted && cycles < runto && !d7_hit) @(posedge clk_sys);
      repeat (2000) @(posedge clk_sys);
      if (d7_hit) $display("      STOPPED: the CPU reached $408032xx after the sizing (where the board loops)");
      $display("      at cycle %0d: last fetch %08x, D6 %08x, RAMSIZ %b, sizing entered %0d times", cycles, last_fetch,
               machine.dbg_regs[63:32], machine.ramsiz, sizing_n);
    end
    repeat (4) @(posedge clk_sys);
    $display("      stopped after %0d cycles: %s", cycles,
             halted ? "the CPU HALTED (double bus fault)" : (since_new >= LOOP_CYCLES) ? "a LOOP (no new fetch address)" : "the cycle limit");
    $display("      overlay cleared at cycle %0d; VIA2 ORA first written at cycle %0d; first RAM write at cycle %0d; %0d RAM writes",
             overlay_off, ramsiz_wr, first_ram_wr, ram_writes);
    $display("      PVIA %08x: overlay %0d ramsiz %b vsyncen* %0d  VIA1 IER %02x IFR %02x  VIA2 IER %02x IFR %02x",
             machine.dbg_via, machine.dbg_via[31], machine.dbg_via[30:29], machine.dbg_via[28],
             machine.dbg_via[27:21], machine.dbg_via[20:14], machine.dbg_via[13:7], machine.dbg_via[6:0]);
    $display("      the first %0d I/O accesses:", io_n);
    for (i = 0; i < io_n; i = i + 1)
      $display("      %6d  %s %08x  fc %0d  data %08x", io_cyc[i], io_rw_l[i] ? "rd" : "wr", io_a[i], io_fc_l[i], io_d[i]);
    if (berrs != 0) $display("      %0d bus errors, the first at cycle %0d", berrs, berr_first);
    $display("      the last %0d fetch addresses:", NRING);
    for (i = 0; i < NRING; i = i + 1) $display("      %08x", ring[(ring_i + i) % NRING]);
    $display("---- PREDICTION for the probe deck (plan 3.5, 4.9): PIFA %08x  PLAS %08x  PACT %0d%s  halted %0d  bus errors %0d  PVIA %08x",
             last_fetch, last_as, cycles, halted ? "" : " and counting", halted, berrs, machine.dbg_via);
    $display("      PREG D6 %08x  D7 %08x (plan 3.8 item 23: D6 nonzero in the test manager is a failed test's code)",
             machine.dbg_regs[63:32], machine.dbg_regs[31:0]);
    check(overlay_off >= 0 && overlay_off < 200, "overlay cleared by the ROM's first VIA writes (DDRA $3D), before cycle 200");
    check(via2_c0 >= 2, "VIA2 DDRA and ORA written with $C0: the RAMSIZ prelude (plan 4.6 item 4)");
    check(first_ram_wr >= 0, "the ROM wrote RAM: the RAM tests began");
    check(berrs == 0, "no bus error on the way");
    check(!halted && since_new >= LOOP_CYCLES, "the run ends in a long loop (the RAM tests'), not a halt or the cycle limit");
    check(machine.dbg_regs[63:32] === 32'h0, "... with D6 = 0: no start-up test has failed (plan 3.8 item 23)");
    check(chip.errors == 0, "the SDRAM model saw no datasheet violation");
    check(machine.via1_pa_ext[6] === !(IICX && IIX) && machine.via2_pb_ext[3] === (IICX && !IIX),
          "identity lines: PA6/PB3 = 1/0 SE/30, 1/1 IIcx, 0/0 IIx (backlog item 7)");

    // ---- phase 3: the programmer's interrupt button, one long press (+NMIPLANT: no latch)
    $display("---- the interrupt button: held for 40,000 clocks, then released");
    if ($test$plusargs("NMIPLANT")) force machine.nmi_req = !nmi_tb_n;
    check(iack7 == 0, "no level-7 acknowledge before the press");
    nmi_tb_n = 1'b0;
    repeat (40000) @(posedge clk_sys);
    nmi_tb_n = 1'b1;
    repeat (20000) @(posedge clk_sys);
    $display("      %0d level-7 acknowledges, %0d frames stacked with vector offset $07C", iack7, vec7c);
    check(iack7 == 1, "one press, one level-7 interrupt (UM 8.1.9: level 7 is taken on its transition)");
    check(vec7c >= 1, "... through the level-7 autovector: a frame with vector offset $07C (vector 31)");

`ifdef EARLYMON
    $display("EARLYMON reads %0d, differ %0d (data %0d, dsack %0d, berr %0d)", em_n, em_bad, em_bad_d, em_bad_ds, em_bad_be);
`endif
    if (fails == 0) $display("==== PASS: %0d checks, the machine runs the ROM from reset into its RAM tests, none failed", pass);
    else $display("==== FAIL: %0d of %0d checks failed", fails, pass + fails);
    $finish;
  end

  initial begin
    #120000000;                                                      // 120 ms
    $display("==== FAIL: timeout");
    $finish;
  end

`ifdef KTRACE
  // IIci stage 1 (SE30_PLAN.md, STAGE 1 DESIGN): every kernel input as the
  // kernel samples it - at each phi1 edge, which is clk_k's under KCLK -
  // and every pace release, one line each, to the file +KTRACE=<name>.
  // Two runs' files must match line for line.
  integer kt_f = 0, kt_p = 0;
  reg [1023:0] kt_name;
  initial if ($value$plusargs("KTRACE=%s", kt_name)) kt_f = $fopen(kt_name, "w");
  always @(posedge machine.cpu.clk) if (machine.cpu.phi1 && kt_f != 0 && reset_n) begin
    kt_p = kt_p + 1;
    $fwrite(kt_f, "%0d go %b bv %b din %h ds %b be %b wa %b wb %b wd %h | a %h bs %b%s\n", kt_p,
            machine.cpu.k_go, machine.cpu.k_beat_valid, machine.cpu.k_din, machine.cpu.k_dsack, machine.cpu.k_berr,
            machine.cpu.w_ack, machine.cpu.w_berr, machine.cpu.w_data, machine.cpu.k_addr, machine.cpu.k_busstate,
            machine.cpu.dbg_pace[35] ? " REL" : "");
  end
  always @(posedge machine.cpu.clk) if (machine.cpu.phi1 && kt_f != 0 && machine.cpu.dbg_pace[35])
    $fwrite(kt_f, "   release pc %h op %h clocks %0d budget %0d\n", machine.cpu.p_pc, machine.cpu.p_op,
            machine.cpu.dbg_pace[26:18], machine.cpu.dbg_pace[17:8]);
`endif

`ifdef EARLYMON
  // IIci timing (SE30_PLAN.md, IIci TIMING TEST 1): would the wrapper latch
  // the same read data, DSACK and BERR one clk earlier - at the phi1 edge
  // that ends S4's first half (s 4 -> 5) instead of the phi2 edge at S5?
  // Every acknowledged read (not posted, not CPU space answered locally)
  // is compared; the first mismatches per address region are printed.
  reg  [31:0] em_din; reg [1:0] em_ds; reg em_be; reg em_ok;
  integer em_n = 0, em_bad = 0, em_bad_d = 0, em_bad_ds = 0, em_bad_be = 0;
  reg [7:0] em_seen [0:255];
  integer em_i;
  initial for (em_i = 0; em_i < 256; em_i = em_i + 1) em_seen[em_i] = 0;
  always @(posedge machine.cpu.clk) begin
    if (machine.cpu.phi1 && machine.cpu.s == 3'd4) begin
      em_din <= machine.cpu.cpu_din; em_ds <= machine.cpu.dsack_n; em_be <= machine.cpu.berr; em_ok <= 1'b1;
    end
    if (machine.cpu.phi2 && machine.cpu.s == 3'd5 && !machine.cpu.post && em_ok) begin
      em_ok <= 1'b0;
      if (machine.cpu.cpu_rw_n) begin
        em_n = em_n + 1;
        if (em_din !== machine.cpu.cpu_din || em_ds !== machine.cpu.dsack_n || em_be !== machine.cpu.berr) begin
          em_bad = em_bad + 1;
          if (em_din !== machine.cpu.cpu_din) em_bad_d = em_bad_d + 1;
          if (em_ds !== machine.cpu.dsack_n) em_bad_ds = em_bad_ds + 1;
          if (em_be !== machine.cpu.berr) em_bad_be = em_bad_be + 1;
          if (em_seen[machine.cpu.cpu_addr[31:24]] < 3) begin
            em_seen[machine.cpu.cpu_addr[31:24]] = em_seen[machine.cpu.cpu_addr[31:24]] + 1;
            $display("EARLYMON %t addr %08x fc %0d siz %0d: early din %08x ds %b be %b / S5 din %08x ds %b be %b",
                     $time, machine.cpu.cpu_addr, machine.cpu.cpu_fc, machine.cpu.cpu_siz,
                     em_din, em_ds, em_be, machine.cpu.cpu_din, machine.cpu.dsack_n, machine.cpu.berr);
          end
        end
      end
    end
  end
`endif

endmodule
