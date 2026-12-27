// tb_iisi.sv - iici_machine as the IIsi (IISI = 1), on the IIsi's ROM and
// Egret's firmware, for comparison against MAME's maciisi (sim/iisi/run.sh).
//
// The memory keeps rtl/iici_sdram.v's times on the MDU's port, in clk_sys
// clocks from the edge that takes the request: a read's longs at 6, 7, 8, 9
// with m_soon at 5, a write's acknowledge at 3, the video's longs from 9.
//
// Plusargs
//   +ROM=<file>     the 512 KB ROM            +EGRET=<file>  4352 bytes
//   +MS=<n>         simulated milliseconds (default 400)
//   +A=<n> +B=<n>   the RAM banks, 0 empty, 1 = 1, 2 = 4, 3 = 16 MB (1, 2)
//   +TRACE=<file>   the 68030's instruction addresses, as MAME's trace
//   +ETRACE=<file>  Egret's
//   +TFROM=<n> +TTO=<n>  trace only between these milliseconds
//   +SCSI=<file>    a raw disk image at SCSI ID 0, written back if +SCSIW
//   +FRAME=<name>   the picture to <name>_<ms>.ppm every +FRAMEMS=<n> (500)
//   +PRAM=<file>    256 bytes of parameter RAM
//   +KEY=<ms>       press Command-Power (the NMI) at this time
//   +MOUSE=<ms>     move the mouse right and down for half a second from here
//   +FASTMEM        Speed Fast
//   +ADBROM=<file>  with -DIICI, the IIci's ADB transceiver's program
//   +REALBOOT       Egret's power-up delays (270 ms) in full; without it
//                   Egret runs five times as fast until it lets the 68030 go

`timescale 1ns/1ps

// Built with -DIICI it is the IIci at its own clocks, to check that a change
// for the IIsi leaves it alone.
`ifdef IICI
  `define HALF 10.0
`else
  `define HALF 12.5
  `define EG m.g_egret.egret
`endif

module tb_iisi;
  // clk_sys 40 MHz, clk_k 20 MHz rising with every second edge of it
  reg clk = 0, clk_k = 0, clk_vid = 0;
  initial forever begin
    #(`HALF) clk = 1; clk_k = !clk_k;
    #(`HALF) clk = 0;
  end
  reg up = 0;                          // the 68030 has been let go
  initial begin
    wait (up);
    forever #8.75 clk_vid = !clk_vid;
  end

  reg tk = 0, tk_q = 0;
  always @(posedge clk_k) tk <= !tk;
  always @(posedge clk) tk_q <= tk;
  wire phi = tk ^ tk_q;

  reg         reset_n = 0;
  reg   [1:0] bank_a = 2'd1, bank_b = 2'd2;
  reg         fastmem = 0;
  wire        fpu_en = !$test$plusargs("NOFPU");   // +NOFPU: the IIsi without its 68882
  wire        mem_req, mem_we, mem_burst, mem_refresh, v_req;
  wire [24:0] mem_addr, v_addr;
  wire  [3:0] mem_be;
  wire [31:0] mem_wdata;
  reg  [31:0] mem_rdata = 0, v_rdata = 0;
  reg         mem_ack = 0, mem_soon = 0, v_ack = 0;
  wire        ce_pix, hsync_n, vsync_n, hblank, vblank, poweroff_req;
  wire  [7:0] vr, vg, vb;
  reg         egret_we = 0;
  reg  [11:0] egret_waddr = 0;
  reg  [15:0] egret_wdata = 0;
  reg         pram_h_we = 0;
  reg   [7:0] pram_h_addr = 0, pram_h_wdata = 0;
  wire        pram_wr;
  reg  [10:0] ps2_key = 0;
  reg  [24:0] ps2_mouse = 0;
  reg  [32:0] timestamp = 0;
  reg   [2:0] scsi_mounted = 0;
  reg  [31:0] scsi_blocks = 0;
  wire [95:0] scsi_lba;
  wire  [2:0] scsi_rd, scsi_wr;
  wire [17:0] scsi_cnt;
  reg   [2:0] scsi_ack = 0;
  reg  [12:0] sb_addr = 0;
  reg  [15:0] sb_dout = 0;
  wire [47:0] sb_din;
  reg         sb_wr = 0;
  wire [31:0] d_addr;
  wire  [2:0] d_fc;
  wire        d_berr, d_halted, d_rw_n;
  wire [63:0] d_regs;
  wire [15:0] audio_l;

  reg         adb_we = 0;
  reg   [8:0] adb_waddr = 0;
  reg  [11:0] adb_wdata = 0;
`ifdef IICI
  iici_machine #(.CDROM_EN(0)) m (
`else
  iici_machine #(.IISI(1), .CDROM_EN(0)) m (
    .egret_we(egret_we), .egret_waddr(egret_waddr), .egret_wdata(egret_wdata),
`endif
    .clk(clk), .clk_k(clk_k), .clk_vid(clk_vid), .portrait(1'b0), .rgb12(1'b0),
    .phi1(!phi), .phi2(phi), .reset_n(reset_n), .bank_a(bank_a), .bank_b(bank_b), .cache_card(2'd0),
    .mem_req(mem_req), .mem_we(mem_we), .mem_burst(mem_burst), .mem_addr(mem_addr), .mem_be(mem_be),
    .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack), .mem_soon(mem_soon), .mem_refresh(mem_refresh),
    .v_req(v_req), .v_addr(v_addr), .v_rdata(v_rdata), .v_ack(v_ack),
    .ce_pix(ce_pix), .vid_r(vr), .vid_g(vg), .vid_b(vb), .hsync_n(hsync_n), .vsync_n(vsync_n),
    .hblank(hblank), .vblank(vblank), .poweroff_req(poweroff_req), .power_off(1'b0),
    .nmi_n(1'b1), .pace_en(!fastmem), .fpu_en(fpu_en), .iixx(fastmem),
    .ps2_key(ps2_key), .ps2_mouse(ps2_mouse), .timestamp(timestamp),
    .pram_h_we(pram_h_we), .pram_h_addr(pram_h_addr), .pram_h_wdata(pram_h_wdata), .pram_h_raddr(8'd0),
    .pram_h_rdata(), .pram_wr(pram_wr),
    .adb_pm_we(adb_we), .adb_pm_waddr(adb_waddr), .adb_pm_wdata(adb_wdata),
    .disk_in(1'b0), .disk_eject(), .disk_cyl(), .trk_cyl(7'd0), .trk_valid(1'b0),
    .trk_addr(), .trk_side(), .trk_bit(1'b0), .moof_cells(18'd0), .moof_period(23'd0),
    .disk_wprot(1'b1), .disk_hd(1'b0), .trk_we(), .trk_wbit(), .trk_cells(),
    .arc_done(), .arc_side(), .arc_start(), .arc_end(), .arc_whole(),
    .scsi_img_mounted(scsi_mounted), .scsi_img_blocks(scsi_blocks),
    .scsi_io_lba(scsi_lba), .scsi_io_rd(scsi_rd), .scsi_io_wr(scsi_wr), .scsi_io_blk_cnt(scsi_cnt),
    .scsi_io_ack(scsi_ack), .scsi_sd_buff_addr(sb_addr), .scsi_sd_buff_dout(sb_dout),
    .scsi_sd_buff_din(sb_din), .scsi_sd_buff_wr(sb_wr),
    .scc_port_in(6'b110_110), .scc_port_out(),
    .audio_l(audio_l), .audio_r(),
    .dbg_addr(d_addr), .dbg_fc(d_fc), .dbg_as_n(), .dbg_rw_n(d_rw_n), .dbg_dsack_n(), .dbg_berr(d_berr),
    .dbg_halted(d_halted), .reset_out_n(), .dbg_regs(d_regs), .dbg_overlay(), .dbg_late(),
    .dbg_din(), .dbg_dout(), .dbg_siz(), .dbg_exc(), .dbg_wrap(), .dbg_mem(), .dbg_xc(), .dbg_fifo(),
    .dbg_jtp(), .dbg_cfg(4'd0), .dbg_int());

  bit       realboot = 0;
  reg [1:0] quick = 0;
`ifdef IICI
  always @(posedge clk) if (reset_n) up <= 1;
  wire cpu_up = reset_n;
`else
  always @(negedge clk) begin
    quick <= quick + 1'b1;
    if (`EG.released) up <= 1;
    else if (reset_n && !realboot) `EG.phase <= (quick == 0) ? 26'd39_999_999 : 26'd0;
  end
  wire cpu_up = m.cpu_reset_n;
`endif

  // ----------------------------------------------------------- the memory
  // 64 MB as longwords, the ROM at 24 MB
  reg [31:0] ram [0:(1<<24)-1];
  reg [23:0] ra, va;
  reg  [3:0] rn = 0;                   // clocks since a read's request
  reg  [2:0] rlen = 0;
  reg  [1:0] wn = 0;
  reg  [4:0] vn = 0;
  always @(posedge clk) begin
    mem_ack <= 0; mem_soon <= 0; v_ack <= 0;
    if (rn != 0) begin
      rn <= rn + 1'b1;
      if (rn == 4'd4) mem_soon <= 1;
      if (rn >= 4'd5) begin
        mem_ack <= 1;
        mem_rdata <= ram[{ra[23:2], ra[1:0] + 2'(rn - 4'd5)}];
        if (rn == 4'd4 + rlen) rn <= 0;
      end
    end
    if (wn != 0) begin wn <= wn + 1'b1; if (wn == 2'd2) begin mem_ack <= 1; wn <= 0; end end
    if (mem_req) begin
      if (mem_we) begin
        wn <= 2'd1;
        if (mem_be[3]) ram[mem_addr[23:0]][31:24] <= mem_wdata[31:24];
        if (mem_be[2]) ram[mem_addr[23:0]][23:16] <= mem_wdata[23:16];
        if (mem_be[1]) ram[mem_addr[23:0]][15:8]  <= mem_wdata[15:8];
        if (mem_be[0]) ram[mem_addr[23:0]][7:0]   <= mem_wdata[7:0];
      end else begin rn <= 4'd1; rlen <= mem_burst ? 3'd4 : 3'd1; ra <= mem_addr[23:0]; end
    end
    if (vn != 0) begin
      vn <= vn + 1'b1;
      if (vn >= 5'd8) begin v_ack <= 1; v_rdata <= ram[va + 24'(vn - 5'd8)]; end
      if (vn == 5'd15) vn <= 0;
    end
    if (v_req) begin vn <= 5'd1; va <= v_addr[23:0]; end
  end

  // ----------------------------------------------------------- the traces
  integer tf = 0, ef = 0;
  reg     tracing = 0;
  wire        k_dec = m.cpu.kernel.decodeopc;
  wire        k_ena = m.cpu.kernel.clkena_in;
  wire [31:0] k_opc = m.cpu.kernel.opcode_pc;
  longint     n_insn = 0;
  always @(posedge clk_k) if (cpu_up && k_ena && k_dec) begin
    n_insn <= n_insn + 1;
    if (tf != 0 && tracing) $fdisplay(tf, "%08X", k_opc);
  end
`ifndef IICI
  always @(posedge clk)
    if (ef != 0 && tracing && `EG.tick && `EG.cpu.fetch_ready) $fdisplay(ef, "%04X", `EG.cpu.regPC);
`endif

  // the ADB line: how often each device has pulled it down
  integer n_kbd = 0, n_mou = 0;
  reg     kp_q = 0, mp_q = 0;
  always @(posedge clk) begin
    kp_q <= m.kbd_pull; mp_q <= m.mouse_pull;
    if (m.kbd_pull && !kp_q) n_kbd <= n_kbd + 1;
    if (m.mouse_pull && !mp_q) n_mou <= n_mou + 1;
  end

  integer n_berr = 0;
`ifdef IICI
  wire    eg_nmi_n = 1, eg_off = 0;
`else
  wire    eg_nmi_n = m.egret_nmi_n, eg_off = m.egret_poweroff;
`endif
  reg     berr_q = 0, halt_q = 0, rst_q = 0, off_q = 0, nmi_q = 1;
  always @(posedge clk) begin
    berr_q <= d_berr; halt_q <= d_halted; rst_q <= cpu_up; off_q <= poweroff_req; nmi_q <= eg_nmi_n;
    if (d_berr && !berr_q) begin
      n_berr <= n_berr + 1;
      if (n_berr < 60) $display("%0.3f ms: bus error at %08X fc %0d rw %b, insn %08X", $realtime / 1e6, d_addr, d_fc, d_rw_n, k_opc);
    end
    if (d_halted && !halt_q) $display("%0.3f ms: the 68030 HALTED, insn %08X", $realtime / 1e6, k_opc);
    if (cpu_up != rst_q) $display("%0.3f ms: the 68030's reset %s", $realtime / 1e6, cpu_up ? "released" : "asserted");
    if (reset_n && poweroff_req && !off_q) $display("%0.3f ms: POWER OFF asked (Egret %b)", $realtime / 1e6, eg_off);
    if (!eg_nmi_n && nmi_q) $display("%0.3f ms: Egret pulls NMI*", $realtime / 1e6);
  end

  // ------------------------------------------------------------- the disk
  string  scsi_file;
  integer sfd = 0, n_rd = 0, n_wr = 0;
  initial begin : disk
    integer size, lo, hi, w, blk, nb;
    reg [31:0] lba;
    if ($value$plusargs("SCSI=%s", scsi_file)) begin
      sfd = $fopen(scsi_file, $test$plusargs("SCSIW") ? "r+b" : "rb");
      if (sfd == 0) $fatal(1, "no disk image: %s", scsi_file);
      void'($fseek(sfd, 0, 2)); size = $ftell(sfd);
      scsi_blocks = size / 512;
      wait (reset_n);
      @(negedge clk) scsi_mounted = 3'b001;
      @(negedge clk) scsi_mounted = 3'b000;
      forever begin
        wait (scsi_rd[0] || scsi_wr[0]);
        lba = scsi_lba[31:0]; nb = scsi_cnt[5:0] + 1;
        void'($fseek(sfd, lba * 512, 0));
        if (scsi_rd[0]) begin
          n_rd++;
          if (n_rd <= 12 || n_rd % 200 == 0) $display("%0.3f ms: disk read %0d: LBA %0d, %0d blocks", $realtime / 1e6, n_rd, lba, nb);
          @(negedge clk) scsi_ack = 3'b001;
          sb_wr = 1;
          for (w = 0; w < 256 * nb; w++) begin
            lo = $fgetc(sfd); hi = $fgetc(sfd);
            sb_addr = 13'(w); sb_dout = {hi[7:0], lo[7:0]};
            @(negedge clk);
          end
          sb_wr = 0;
        end else begin
          n_wr++;
          if (n_wr <= 5) $display("%0.3f ms: disk write %0d: LBA %0d, %0d blocks", $realtime / 1e6, n_wr, lba, nb);
          @(negedge clk) scsi_ack = 3'b001;
          for (w = 0; w < 256 * nb; w++) begin
            sb_addr = 13'(w);
            repeat (3) @(negedge clk);
            if ($test$plusargs("SCSIW")) $fwrite(sfd, "%c%c", sb_din[7:0], sb_din[15:8]);
          end
        end
        scsi_ack = 0;
        repeat (4) @(negedge clk);
      end
    end
  end

  // ---------------------------------------------------------- the picture
  string  frame_name;
  integer frame_ms = 500, pf = 0, next_frame = 0;
  reg     vb_q = 1, hb_q = 1, shooting = 0;
  reg [23:0] line [0:1023];
  reg [7:0]  shot [0:640*480*3-1];
  integer px = 0, py = 0, i3;
  bit     want_frames = 0;
  always @(posedge clk_vid) if (want_frames && ce_pix) begin
    vb_q <= vblank; hb_q <= hblank;
    if (vblank && !vb_q && shooting) begin
      shooting <= 0;
      pf = $fopen($sformatf("%s_%04d.ppm", frame_name, $rtoi($realtime / 1e6)), "wb");
      $fwrite(pf, "P6\n640 480\n255\n");
      for (i3 = 0; i3 < 640*480*3; i3++) $fwrite(pf, "%c", shot[i3]);
      $fclose(pf);
    end
    if (!vblank && vb_q && $realtime / 1e6 >= next_frame) begin
      shooting <= 1; next_frame <= next_frame + frame_ms;
    end
    if (vblank) begin px <= 0; py <= 0; end
    else if (!hblank) begin
      if (px < 640 && py < 480) begin
        shot[(py*640+px)*3] <= vr; shot[(py*640+px)*3+1] <= vg; shot[(py*640+px)*3+2] <= vb;
      end
      px <= px + 1;
    end else if (!hb_q) begin px <= 0; py <= py + 1; end
  end

  // -------------------------------------------------------------- the run
  string  name;
  integer ms, fd, i, b0, b1, b2, b3, t, key_ms = -5000, mouse_ms = -5000, tfrom = 0, tto = 1 << 30, every;
  initial begin
    if (!$value$plusargs("MS=%d", ms)) ms = 400;
    void'($value$plusargs("A=%d", bank_a));
    void'($value$plusargs("B=%d", bank_b));
    void'($value$plusargs("KEY=%d", key_ms));
    void'($value$plusargs("MOUSE=%d", mouse_ms));
    void'($value$plusargs("TFROM=%d", tfrom));
    void'($value$plusargs("TTO=%d", tto));
    void'($value$plusargs("FRAMEMS=%d", frame_ms));
    if ($test$plusargs("FASTMEM")) fastmem = 1;
    realboot = $test$plusargs("REALBOOT");
    want_frames = $value$plusargs("FRAME=%s", frame_name);
    if ($value$plusargs("TRACE=%s", name)) tf = $fopen(name, "w");
    if ($value$plusargs("ETRACE=%s", name)) ef = $fopen(name, "w");
    fd = $fopen("rtl/fpu/ucode/ucode.urom.hex", "r");
    if (fd == 0) $fatal(1, "run from the repo root: the 68882's microcode is not here");
    $fclose(fd);
    for (i = 0; i < (1<<24); i = i + 1) ram[i] = 32'd0;
    if (!$value$plusargs("ROM=%s", name)) $fatal(1, "+ROM=<file>");
    fd = $fopen(name, "rb");
    if (fd == 0) $fatal(1, "no ROM: %s", name);
    for (i = 0; i < 'h20000; i = i + 1) begin
      b0 = $fgetc(fd); b1 = $fgetc(fd); b2 = $fgetc(fd); b3 = $fgetc(fd);
      ram['h600000 + i] = {b0[7:0], b1[7:0], b2[7:0], b3[7:0]};
    end
    $fclose(fd);
    $display("ROM %08X", ram['h600000]);
`ifdef IICI
    if (!$value$plusargs("ADBROM=%s", name)) $fatal(1, "+ADBROM=<file>");
    fd = $fopen(name, "rb");
    if (fd == 0) $fatal(1, "no transceiver program: %s", name);
    for (i = 0; i < 512; i = i + 1) begin
      b0 = $fgetc(fd); b1 = $fgetc(fd);
      @(negedge clk) adb_we = 1; adb_waddr = 9'(i); adb_wdata = {b1[3:0], b0[7:0]};
    end
    @(negedge clk) adb_we = 0;
    $fclose(fd);
`else
    if (!$value$plusargs("EGRET=%s", name)) $fatal(1, "+EGRET=<file>");
    fd = $fopen(name, "rb");
    if (fd == 0) $fatal(1, "no firmware: %s", name);
    for (i = 0; i < 2176; i = i + 1) begin
      b0 = $fgetc(fd); b1 = $fgetc(fd);
      @(negedge clk) egret_we = 1; egret_waddr = 12'(i); egret_wdata = {b1[7:0], b0[7:0]};
    end
    @(negedge clk) egret_we = 0;
    $fclose(fd);
`endif
    if ($value$plusargs("PRAM=%s", name)) begin
      fd = $fopen(name, "rb");
      if (fd == 0) $fatal(1, "no PRAM: %s", name);
      for (i = 0; i < 256; i = i + 1) begin
        b0 = $fgetc(fd);
        @(negedge clk) pram_h_we = 1; pram_h_addr = 8'(i); pram_h_wdata = b0[7:0];
      end
      @(negedge clk) pram_h_we = 0;
      $fclose(fd);
    end
    // 2026-12-25 12:00:00, whole at bit 32's change
    @(negedge clk) timestamp = {1'b1, 32'd1798200000};
    repeat (20) @(negedge clk);
    reset_n = 1;
    every = (ms > 1000) ? 100 : 25;
    for (t = 0; t < ms; t++) begin
      tracing = (t >= tfrom && t < tto);
      if (t == key_ms) begin              // Command, then Power
        ps2_key = {!ps2_key[10], 1'b1, 1'b0, 8'h11};
      end
      if (t == key_ms + 60) ps2_key = {!ps2_key[10], 1'b1, 1'b1, 8'h37};
      if (t == key_ms + 1500) ps2_key = {!ps2_key[10], 1'b0, 1'b1, 8'h37};
      if (t == key_ms + 1550) ps2_key = {!ps2_key[10], 1'b0, 1'b0, 8'h11};
      if (t >= mouse_ms && t < mouse_ms + 500 && t % 16 == 0)
        ps2_mouse = {!ps2_mouse[24], 8'hF8, 8'h08, 2'b00, 1'b1, 1'b0, 4'b1000};
      #1000000;
      if ((t + 1) % every == 0)
        $display("%0d ms: %0d insns, pc %08X, D6 %08X D7 %08X; reads %0d, ADB pulls kbd %0d mouse %0d", t + 1, n_insn, k_opc,
                 d_regs[63:32], d_regs[31:0], n_rd, n_kbd, n_mou);
    end
    // HWCfgFlags ($0B22, the low word of the long at $0B20): bit 12 hwCbFPU, the ROM's own FPU probe
    $display("HWCfgFlags %04X: FPU %0d", ram['h2C8][15:0], ram['h2C8][12]);
    if (tf != 0) $fclose(tf);
    if (ef != 0) $fclose(ef);
    if (sfd != 0) $fclose(sfd);
    $finish;
  end
endmodule
