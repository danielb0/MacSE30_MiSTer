// iisi_egret.sv - the Macintosh IIsi's Egret: a 68HC05E1 running Apple's own
// firmware (344S0100, or the later 341S0851), which holds the ADB, the clock,
// the parameter RAM, the soft power and the 68030's reset.
//
// The pins, from the firmware, Apple's IIsi developer note and MAME's
// egret.cpp:
//   PA7 out  pulls the ADB line low       PB7 out  DFAC clock (no DFAC here)
//   PA6 in   the ADB line                 PB6      DFAC data
//   PA5 in   1: Egret controls the power  PB5      the VIA's CB2, both ways
//   PA4 out  DFAC latch                   PB4 out  the VIA's CB1
//   PA3 out  TEST*, the MDU's reset       PB3 in   the VIA's PB5, system session
//   PA2 in   the keyboard's Power key*    PB2 in   the VIA's PB4, VIA full
//   PA1 in   the rear power switch*       PB1 out  the VIA's PB3, transceiver
//   PA0 out  power fail warning*: high             session*
//            turns the supply on, low     PB0 in   +5 V is up
//            off; let go once it is up
//   PC3      RESET*, driven, then sensed  PC1 in   the trickle supply is up
//   PC2 out  NMI*                         PC0      pulled up
// The firmware lets TEST* go first and RESET* about 100 ms later.
//
// The real chip runs from the trickle supply, so its cold start (the clearing
// of the parameter RAM, the crystal's slow clock) happens only when its battery
// goes in.  Here every reset of the core is a cold start, so: the bus clock is
// the PLL's 2.097152 MHz from the first instruction; the firmware's clearing
// is kept off the parameter RAM; the seconds are counted outside the firmware
// and handed to it as it releases the 68030; and the Power key reads pressed
// until the supply is up, as someone turning the machine on.

`timescale 1ns/1ps

module iisi_egret #(
  parameter integer CLK_HZ = 40_000_000,
  parameter integer BUS_HZ = 2_097_152,
  parameter         MAME_PINS = 0      // simulation: MAME's port inputs, to compare traces
) (
  input             clk,
  input             reset_n,           // the core's reset

  // the firmware's download: 4352 bytes, two at a time, the first in the low half
  input             rom_we,
  input      [11:0] rom_waddr,
  input      [15:0] rom_wdata,

  input      [32:0] timestamp,         // hps_io's: Unix time, bit 32 toggles when it is whole

  // the parameter RAM's host port (se30_pram.v)
  input             h_we,
  input       [7:0] h_addr,
  input       [7:0] h_wdata,
  input       [7:0] h_raddr,
  output reg  [7:0] h_rdata,           // h_raddr's byte a clock later
  output            pram_wr,           // the firmware wrote it

  // the VIA
  input             via_full,          // PB4
  input             sys_session,       // PB5
  output            xcvr_session_n,    // PB3
  output            cb1,
  input             cb2_in,            // the line as the VIA leaves it
  output            cb2_out,
  output            cb2_oe,

  input             adb_line,
  output            adb_pull,

  input             power_key_n,       // the keyboard's Power key
  input             power_sw_n,        // the rear switch
  input             reset_line_n,      // RESET* without Egret: the 68030's RESET instruction
  output reg        test_n,            // TEST*
  output reg        cpu_reset_n,       // RESET*, Egret's part
  output reg        nmi_n = 1'b1,
  output            power_off          // the supply told to turn off
);

  // ------------------------------------------------------- the bus clock
  localparam PW = $clog2(CLK_HZ);
  reg  [PW-1:0] phase = 0;
  wire [PW:0]   phase_n = {1'b0, phase} + BUS_HZ[PW:0];
  wire          tick = reset_n && (phase_n >= CLK_HZ[PW:0]);
  wire [PW:0]   phase_w = phase_n - CLK_HZ[PW:0];
  always @(posedge clk)
    if (!reset_n) phase <= 0;
    else phase <= tick ? phase_w[PW-1:0] : phase_n[PW-1:0];

  // ------------------------------------------------------------- the CPU
  wire [15:0] addr16;
  wire [12:0] addr = addr16[12:0];
  wire        rd;
  wire  [7:0] wdata;
  reg   [7:0] rdata;
  wire        wr = tick && !rd;
  wire        stopped;
  reg   [7:0] timer_ctrl, cpi_ctrl, pll_ctrl;
  reg  [16:0] tcnt;                    // the free-running timer
  m68hc05_core cpu (
    .clk(clk), .cen(tick), .rst(reset_n), .irq(1'b1),
    .timer_irq(!((timer_ctrl[7] && timer_ctrl[5]) || (timer_ctrl[6] && timer_ctrl[4]))),
    .onesec_irq(!(cpi_ctrl[6] && cpi_ctrl[4])),
    .addr(addr16), .wr(rd), .datain(rdata), .dataout(wdata),
    .state(), .stopped(stopped), .waiting());

  // ------------------------------------------------------------- the ROM
  // $0F00-$1FFF
  (* ramstyle = "M10K, no_rw_check" *) reg [15:0] rom [0:2175];
  reg  [15:0] rom_q;
  reg         rom_odd;
  wire [12:0] rom_a = addr - 13'h0F00;
  always @(posedge clk) begin
    if (rom_we && rom_waddr < 12'd2176) rom[rom_waddr] <= rom_wdata;
    rom_q <= rom[rom_a[12:1]];
    rom_odd <= rom_a[0];
  end
  wire        rom_sel = addr >= 13'h0F00;

  // ----------------------------------------------------------- the clock
  // the seconds since 1904, whatever the machine does
  localparam SW = $clog2(CLK_HZ);
  reg  [SW-1:0] sec_cnt = 0;
  reg           sec_tick = 0;
  reg    [31:0] secs = 0;
  reg           ts_q = 0;
  always @(posedge clk) begin
    ts_q <= timestamp[32];
    sec_tick <= (sec_cnt == CLK_HZ - 1);
    sec_cnt <= (sec_cnt == CLK_HZ - 1) ? {SW{1'b0}} : sec_cnt + 1'b1;
    if (timestamp[32] != ts_q) secs <= timestamp[31:0] + 32'd2082844800;
    else if (sec_tick) secs <= secs + 1'b1;
  end

  // ------------------------------------------------------------ the RAMs
  // $0090-$00FF: the firmware's variables and stack, its clock at $AB-$AE;
  // $0100-$01FF: the parameter RAM
  wire        ram_sel  = (addr >= 13'h0090) && (addr < 13'h0100);
  wire        pram_sel = (addr[12:8] == 5'h01);
  reg         released;                // the 68030's first release: the machine is up
  reg   [2:0] seed;                    // the seconds going in, a byte a clock: 4 to 1
  (* ramstyle = "MLAB, no_rw_check" *) reg [7:0] ram [0:127];
  wire        ram_we = (seed != 0) || (wr && ram_sel);
  wire  [6:0] ram_wa = (seed != 0) ? 7'h2F - {4'd0, seed} : addr[6:0];
  wire  [7:0] ram_wd = (seed == 3'd4) ? secs[31:24] : (seed == 3'd3) ? secs[23:16] :
                       (seed == 3'd2) ? secs[15:8]  : (seed == 3'd1) ? secs[7:0] : wdata;
  always @(posedge clk) if (ram_we) ram[ram_wa] <= ram_wd;
  wire  [7:0] ram_q = ram[addr[6:0]];

  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] pram [0:255];
  reg   [7:0] pram_q;
  integer n;
  initial for (n = 0; n < 256; n = n + 1) pram[n] = 8'h00;
  assign      pram_wr = wr && pram_sel && released;
  // one write port: the host loads only while the machine is held in reset
  wire        p_we = h_we || pram_wr;
  wire  [7:0] p_wa = h_we ? h_addr : addr[7:0];
  wire  [7:0] p_wd = h_we ? h_wdata : wdata;
  always @(posedge clk) if (p_we) pram[p_wa] <= p_wd;
  always @(posedge clk) pram_q <= pram[addr[7:0]];
  (* ramstyle = "M10K, no_rw_check" *) reg [7:0] pram_h [0:255];
  initial for (n = 0; n < 256; n = n + 1) pram_h[n] = 8'h00;
  always @(posedge clk) begin
    if (p_we) pram_h[p_wa] <= p_wd;
    h_rdata <= pram_h[h_raddr];
  end

  // ----------------------------------------------------------- the ports
  reg   [7:0] pa_l, pb_l, pa_d, pb_d;
  reg   [3:0] pc_l, pc_d;
  wire        line_reset_n = reset_line_n && cpu_reset_n;
  reg         supply;                  // the power supply, as PA0 last told it
  wire  [7:0] pa_i = MAME_PINS ? {1'b0, adb_line, 6'b000000}
                               : {1'b0, adb_line, 2'b10, test_n, power_key_n && supply, power_sw_n, supply};
  wire  [7:0] pb_i = {2'b11, cb2_in, 1'b0, sys_session, via_full, 1'b1, MAME_PINS ? 1'b1 : supply};
  wire  [3:0] pc_i = MAME_PINS ? 4'b0000 : {line_reset_n, 3'b111};
  wire  [7:0] pa = (pa_l & pa_d) | (pa_i & ~pa_d);
  wire  [7:0] pb = (pb_l & pb_d) | (pb_i & ~pb_d);
  wire  [3:0] pc = (pc_l & pc_d) | (pc_i & ~pc_d);

  assign adb_pull       = pa_d[7] && pa_l[7];
  assign xcvr_session_n = !pb_d[1] || pb_l[1];
  assign cb1            = !pb_d[4] || pb_l[4];
  assign cb2_out        = pb_l[5];
  assign cb2_oe         = pb_d[5];
  assign power_off      = released && !supply;
  // both resets held until the firmware first lets them go; registers, since
  // they reach asynchronous resets
  reg         test_up;
  always @(posedge clk)
    if (!reset_n) begin test_n <= 0; cpu_reset_n <= 0; nmi_n <= 1; end
    else begin
      test_n      <= test_up  && !(pa_d[3] && !pa_l[3]);
      cpu_reset_n <= released && !(pc_d[3] && !pc_l[3]);
      nmi_n       <= !released || !(pc_d[2] && !pc_l[2]);
    end

  always @* begin
    rdata = 8'h00;
    if (rom_sel)       rdata = rom_odd ? rom_q[15:8] : rom_q[7:0];
    else if (ram_sel)  rdata = ram_q;
    else if (pram_sel) rdata = pram_q;
    else case (addr)
      13'h0000: rdata = pa;
      13'h0001: rdata = pb;
      13'h0002: rdata = {4'd0, pc};
      13'h0004: rdata = pa_d;
      13'h0005: rdata = pb_d;
      13'h0006: rdata = {4'd0, pc_d};
      13'h0007: rdata = pll_ctrl;
      13'h0008: rdata = timer_ctrl;
      13'h0009: rdata = tcnt[9:2];
      13'h0012: rdata = cpi_ctrl;
      default: ;
    endcase
  end

  // ---------------------------------------------------------- the timers
  // the timer overflow every 1024 bus clocks, the real-time interrupt every
  // 2^14 to 2^17, the periodic interrupt once a second
  wire [16:0] rti_mask = (17'h04000 << timer_ctrl[1:0]) - 1'b1;
  always @(posedge clk)
    if (!reset_n) begin
      pa_l <= 0; pb_l <= 0; pc_l <= 0; pa_d <= 0; pb_d <= 0; pc_d <= 0;
      pll_ctrl <= 8'h2D; timer_ctrl <= 8'h03; cpi_ctrl <= 0; tcnt <= 0;
      released <= 0; test_up <= 0; seed <= 0; supply <= 0;
    end else begin
      if (seed != 0) seed <= seed - 1'b1;
      if (pa_d[0]) supply <= pa_l[0];
      if (stopped) begin tcnt <= 0; timer_ctrl[7:6] <= 0; end
      else if (tick) begin
        tcnt <= tcnt + 1'b1;
        if (tcnt[9:0] == 10'h3FF) timer_ctrl[7] <= 1;
        if ((tcnt & rti_mask) == rti_mask) timer_ctrl[6] <= 1;
      end
      if (sec_tick && cpi_ctrl[4]) cpi_ctrl[6] <= 1;
      if (wr) case (addr)
        13'h0000: begin pa_l <= wdata; if (pa_d[3] && wdata[3]) test_up <= 1; end
        13'h0001: pb_l <= wdata;
        13'h0002: begin
          pc_l <= wdata[3:0];
          if (pc_d[3] && wdata[3] && !released) begin released <= 1; seed <= 3'd4; end
        end
        13'h0004: pa_d <= wdata;
        13'h0005: pb_d <= wdata;
        13'h0006: pc_d <= wdata[3:0];
        13'h0007: pll_ctrl <= wdata;
        13'h0008: timer_ctrl <= {timer_ctrl[7:6] & wdata[7:6], wdata[5:4], 2'd0, wdata[1:0]};
        13'h0012: cpi_ctrl <= {1'b0, cpi_ctrl[6] & wdata[6], 1'b0, wdata[4], 4'd0};
        default: ;
      endcase
    end

endmodule
