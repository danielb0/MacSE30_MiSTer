// tb_iici_rbv.v - the IIci's RBV held to Apple's specification 343S1019-A (S)
// and SE30_PLAN.md "THE RBV".
//
// WHAT THIS PROVES
//   1. data B: the outputs as written, SND.EXT* low, the NuChip's TM bits in
//   2. $12 / $13: set / clear on bit 7, read back with bit 7 0 / 1; $02 the
//      slot lines' levels, bit 7 0; $03 the flags set by their lines'
//      edges, cleared by a 1 written with bit 7 set, bit 7 the enabled OR,
//      irq_n with it; $01 reads 0          S 6.2.2-6.2.4, 6.2.7-6.2.11
//   3. $10: the sense read only, bit 2 always 0, VID.3ST    S 6.2.5, 6.2.12
//   4. the video interrupt: $02 bit 6 follows the level of vertical
//      blanking; enabled in $12 its start sets ANY.SLOT; the ROM driver's
//      wait-for-VBL twice in a row                              S 6.2.10
//   5. timing: 864 x 525 dots a frame, HS 64 dots, VS 3 lines, 640 x 480
//      shown, 66.67 Hz; with PORTRAIT=1 832 x 918, HS 80, VS 3, 640 x
//      870, 75.0 Hz; with RGB12=1 (the 12-inch RGB, S 6.2.12 (c)) 640 x
//      407, HS 32, VS 3, 512 x 384, 60.15 Hz - each from clk_vid
//                                          Tables 12-5/6; LC 475 note 2-2
//   6. the Bt478: write address, R G B, readback through the read
//      address, the pixel mask
//   7. pixels: a frame at 1 bpp and one at 8 bpp (the portrait: 4 bpp,
//      its deepest) from a frame buffer, each
//      dot the CLUT entry of its bits (1 bpp: entries 254-255), the FIFO
//      never empty when a pixel is due, a frame's longs fetched
//   8. the 60.15 Hz tick on VIA1 CA1
//
// The MDU's part is the bench's: on vid_req it delivers 8 longs from an
// address counter that vid_frame restarts, LAT clks after the request.

`timescale 1ns/1ps

module tb_iici_rbv;
  parameter PORTRAIT = 0;              // run.sh runs the three monitors
  parameter RGB12 = 0;                 // the 12-inch RGB, 512 x 384 (with PORTRAIT 0)
  reg clk = 0, clk_vid = 0, reset_n = 0;
  always #10 clk = !clk;
  always #8.75 clk_vid = !clk_vid;     // 57.142857 MHz, the board's (pll_iici: 1200 / 21)
  localparam integer HT = PORTRAIT ? 832 : RGB12 ? 640 : 864, VT = PORTRAIT ? 918 : RGB12 ? 407 : 525;
  localparam integer VV = PORTRAIT ? 870 : RGB12 ? 384 : 480, HA = RGB12 ? 512 : 640;
  localparam integer HSW = PORTRAIT ? 80 : RGB12 ? 32 : 64;
  reg [5:0] c16_acc = 0; reg c16_en = 0;      // 15.6672 MHz-ish: 5 in 16 (enough for the registers)
  always @(posedge clk) begin c16_acc <= c16_acc + 1; c16_en <= (c16_acc[1:0] == 0); end

  reg        rbv_sel = 0, vdac_sel = 0, strobe = 0, rw = 1;
  reg  [4:0] addr = 0;
  reg  [7:0] wdata = 0;
  wire [7:0] rdata;
  reg        scsi_irq = 0, scsi_drq = 0, asc_irq_n = 1, exp_irq_n = 1;
  reg  [2:0] slot_irq_n = 3'b111;
  reg  [1:0] nb_tm = 2'b00;
  wire       irq_n, tick_n, cflush_n, cenable_n, poweroff_n, buslk_n;
  wire       vid_req, vid_frame, ce_pix, hs_n, vs_n, hblank, vblank;
  reg        vid_ld = 0;
  reg [31:0] vid_data = 0;
  wire [7:0] r, g, b;
  wire [15:0] under;

  iici_rbv rbv (
    .clk(clk), .clk_vid(clk_vid), .reset_n(reset_n), .c16_en(c16_en), .portrait(PORTRAIT[0]), .rgb12(RGB12[0]),
    .rbv_sel(rbv_sel), .vdac_sel(vdac_sel), .strobe(strobe), .addr(addr), .rw(rw), .wdata(wdata), .rdata(rdata),
    .scsi_irq(scsi_irq), .scsi_drq(scsi_drq), .asc_irq_n(asc_irq_n), .exp_irq_n(exp_irq_n),
    .slot_irq_n(slot_irq_n), .nb_tm(nb_tm), .irq_n(irq_n), .tick_n(tick_n),
    .cflush_n(cflush_n), .cenable_n(cenable_n), .poweroff_n(poweroff_n), .buslk_n(buslk_n),
    .vid_req(vid_req), .vid_frame(vid_frame), .vid_ld(vid_ld), .vid_data(vid_data),
    .ce_pix(ce_pix), .r(r), .g(g), .b(b), .hs_n(hs_n), .vs_n(vs_n), .hblank(hblank), .vblank(vblank),
    .dbg_underflow(under));

  // ---------------------------------------------- the frame buffer (MDU's part)
  reg [31:0] fb [0:76799];             // 640 x 480 x 8 bpp
  integer vaddr = 0, fetched = 0, LAT = 12, wait_n = 0;
  reg req_q = 0;
  initial begin : mdu
    integer k;
    forever begin
      @(posedge clk);
      if (vid_frame) vaddr = 0;
      if (vid_req && !req_q) begin
        repeat (LAT) @(posedge clk);
        for (k = 0; k < 8; k = k + 1) begin
          vid_data <= fb[vaddr]; vaddr = vaddr + 1; fetched = fetched + 1;
          vid_ld <= 1; @(posedge clk); vid_ld <= 0;
          @(posedge clk);
        end
      end
      req_q = vid_req;
    end
  end

  // ------------------------------------------------------------ the CPU
  task wr8(input dac, input [4:0] a, input [7:0] d);
    begin
      @(posedge clk); while (!c16_en) @(posedge clk);
      rbv_sel = !dac; vdac_sel = dac; addr = a; rw = 0; wdata = d; strobe = 1;
      @(posedge clk); strobe = 0; rbv_sel = 0; vdac_sel = 0; rw = 1;
      #1;                                       // the register has taken it
    end
  endtask
  reg [7:0] q;
  task rd8(input dac, input [4:0] a);
    begin
      @(posedge clk); while (!c16_en) @(posedge clk);
      rbv_sel = !dac; vdac_sel = dac; addr = a; rw = 1; strobe = 1;
      #1 q = rdata;
      @(posedge clk); strobe = 0; rbv_sel = 0; vdac_sel = 0;
    end
  endtask

  integer pass = 0, fails = 0;
  task check(input ok, input [8*90-1:0] what);
    begin if (ok) pass = pass + 1; else begin fails = fails + 1; $display("FAIL: %0s", what); end end
  endtask

  // ------------------------------------------------------- the picture
  // every displayed dot of a frame against the frame buffer and the CLUT
  integer px = 0, py = 0, bad = 0, frames = 0, dots = 0, hs_w = 0, hs_at = -1, vs_lines = 0, act = 0;
  integer depth_t = 0, fdots = 0, frame_dots = 0;
  reg [23:0] exp_clut [0:255];
  reg        checking = 0;
  reg        vb_q = 1, hb_q = 1, vs_q = 1, hs_q = 1;
  integer    cx = 0, cy = 0;
  function [7:0] expect_idx(input integer x, input integer y);
    reg [31:0] l; integer bit0, bits;
    begin
      bits = 1 << depth_t;
      l = fb[(y * HA * bits + x * bits) / 32];
      bit0 = (x * bits) % 32;
      case (depth_t)
        0: expect_idx = {7'h7F, l[31 - bit0]};
        2: expect_idx = {4'hF, l[31 - bit0 -: 4]};
        3: expect_idx = l[31 - bit0 -: 8];
        default: expect_idx = 8'h00;
      endcase
    end
  endfunction
  always @(posedge clk_vid) if (ce_pix && reset_n) begin
    // the output stage is two dots behind the counters: follow its blanking
    if (!hblank && hb_q) cx = 0;
    if (!vblank && vb_q) begin cy = 0; frame_dots = fdots; fdots = 0; end
    fdots = fdots + 1;
    if (!hblank && !vblank && checking) begin
      if ({r, g, b} !== exp_clut[expect_idx(cx, cy)]) begin
        if (bad < 5) $display("      dot (%0d,%0d): %06x, expected %06x (index %02x)", cx, cy, {r, g, b}, exp_clut[expect_idx(cx, cy)], expect_idx(cx, cy));
        bad = bad + 1;
      end
      act = act + 1;
    end
    if (!hblank && !vblank) cx = cx + 1;
    if (hblank && !hb_q && !vblank) cy = cy + 1;
    if (!hs_n) hs_w = hs_w + 1;
    hb_q = hblank; vb_q = vblank; hs_q = hs_n;
  end

  // ------------------------------------------------------------ tests
  integer i, t0, t1, n;
  real fr;
  initial begin
    for (i = 0; i < 76800; i = i + 1) fb[i] = {$random} ;
    repeat (4) @(posedge clk); reset_n = 1;

    // 1: data B
    wr8(0, 5'h00, 8'h8F); rd8(0, 5'h00);
    check(q == 8'h8F && cflush_n && cenable_n && poweroff_n && buslk_n, "data B: $8F as written, SNDEXT low");
    nb_tm = 2'b10; rd8(0, 5'h00); check(q == 8'hAF, "data B: v2TM0A in bit 5");
    nb_tm = 2'b00; wr8(0, 5'h00, 8'h86); check(!cenable_n && cflush_n == 0 && poweroff_n, "data B: /CEnable 0 and /CFLUSH 0 drive their pins");
    wr8(0, 5'h00, 8'h8F);

    // 2: enables, slots, flags (S 6.2.3, 6.2.4, 6.2.7, 6.2.8, 6.2.10, 6.2.11)
    wr8(0, 5'h13, 8'h7F); wr8(0, 5'h12, 8'hFF);
    rd8(0, 5'h12); check(q == 8'h7F, "$12 <- $FF sets every slot enable; bit 7 reads 0");
    rd8(0, 5'h13); check(q == 8'h80, "$13 <- $7F clears every enable; bit 7 reads 1");
    wr8(0, 5'h01, 8'hFF); rd8(0, 5'h01); check(q == 8'h00, "$01 always reads 0");
    wr8(0, 5'h12, 8'h40); wr8(0, 5'h03, 8'hFF);          // the video's enable off for the slot tests; the flags cleared
    rd8(0, 5'h02); check((q | 8'h40) == 8'h7F, "$02: no slot line low - bits 5-0 high, bit 7 reads 0");
    rd8(0, 5'h03); check(q == 8'h00, "$03: no flag");
    slot_irq_n = 3'b101; rd8(0, 5'h02); check((q | 8'h40) == 8'h6F, "$02: slot $D's line low in bit 4");
    rd8(0, 5'h03); check(q == 8'h02, "$03: the line's fall set ANY.SLOT, bit 7 off with it disabled");
    check(irq_n, "no interrupt while $13 has bit 1 off");
    wr8(0, 5'h13, 8'h82); rd8(0, 5'h03); check(q == 8'h82 && !irq_n, "$13 <- $82: the slot flag interrupts, $03 bit 7 set");
    wr8(0, 5'h03, 8'h02); rd8(0, 5'h03); check(q == 8'h82, "a write to $03 with bit 7 clear has no effect");
    wr8(0, 5'h03, 8'h82); rd8(0, 5'h03); check(q == 8'h00 && irq_n, "$03 <- $82 clears the flag though the line is still low: set by the edge");
    slot_irq_n = 3'b111; rd8(0, 5'h03); slot_irq_n = 3'b101; rd8(0, 5'h03);
    check(q == 8'h82 && !irq_n, "the line's next fall sets it again");
    wr8(0, 5'h12, 8'h10); wr8(0, 5'h03, 8'h82); rd8(0, 5'h03); check(q == 8'h00 && irq_n, "$12 <- $10 disables slot $D: cleared, its low line sets nothing");
    slot_irq_n = 3'b111; wr8(0, 5'h12, 8'h90);
    scsi_irq = 1; asc_irq_n = 0; scsi_drq = 1; exp_irq_n = 0;
    rd8(0, 5'h03); check(q == 8'h1D, "$03: SND 4, SCSI IRQ 3, EXP.IRQ 2, DRQ 0, set though disabled");
    wr8(0, 5'h13, 8'h91); check(!irq_n, "an enabled sound flag interrupts");
    scsi_irq = 0; asc_irq_n = 1; scsi_drq = 0; exp_irq_n = 1;
    rd8(0, 5'h03); check(q == 8'h9D, "the flags stay when their lines go back");
    wr8(0, 5'h03, 8'h9F); rd8(0, 5'h03); check(q == 8'h00 && irq_n, "$03 <- $9F clears them");
    wr8(0, 5'h13, 8'hFF); rd8(0, 5'h13); check(q == 8'h9F, "$13: bits 5 and 6 always read 0");
    wr8(0, 5'h13, 8'h7F);

    // 3: $10
    wr8(0, 5'h10, 8'h40); rd8(0, 5'h10);
    check(q == (PORTRAIT ? 8'h48 : RGB12 ? 8'h50 : 8'h70), "$10: the sense read only (110 640 x 480, 001 portrait, 010 12-inch RGB), bit 6 as written");
    wr8(0, 5'h10, 8'hFF); rd8(0, 5'h10); check(q == (PORTRAIT ? 8'hCB : RGB12 ? 8'hD3 : 8'hF3), "$10: the sense bits ignore writes, bit 2 always reads 0");
    rd8(0, 5'h02); check(q[6] == 1'b1, "VID.3ST: $02 bit 6 follows the SLOT0.IRQ* pin (not connected: high)");
    wr8(0, 5'h10, 8'h00);

    // 6: the Bt478
    wr8(1, 5'h00, 8'h10); wr8(1, 5'h04, 8'h12); wr8(1, 5'h04, 8'h34); wr8(1, 5'h04, 8'h56);
    wr8(1, 5'h04, 8'h78); wr8(1, 5'h04, 8'h9A); wr8(1, 5'h04, 8'hBC);
    wr8(1, 5'h0C, 8'h10); rd8(1, 5'h04); n = q; rd8(1, 5'h04); n = (n << 8) | q; rd8(1, 5'h04); n = (n << 8) | q;
    rd8(1, 5'h04); check(n == 24'h123456 && q == 8'h78, "Bt478: entries $10 and $11 written, read back in turn");
    rd8(1, 5'h00); check(q == 8'h12, "Bt478: the write address advanced past each entry");

    // the CLUT for the pictures: every entry distinct
    wr8(1, 5'h00, 8'h00);
    for (i = 0; i < 256; i = i + 1) begin
      exp_clut[i] = {i[7:0], ~i[7:0], i[7:0] ^ 8'h5A};
      wr8(1, 5'h04, exp_clut[i][23:16]); wr8(1, 5'h04, exp_clut[i][15:8]); wr8(1, 5'h04, exp_clut[i][7:0]);
    end

    // 4: the video interrupt (S 6.2.10: bit 6 follows the level of vertical blanking)
    wr8(0, 5'h12, 8'h40); wr8(0, 5'h03, 8'hFF);          // off
    while (vblank) @(posedge clk); while (!vblank) @(posedge clk); repeat (8) @(posedge clk);
    rd8(0, 5'h02); check(q[6] == 1'b0, "$02 bit 6 low in vertical blanking with the interrupt off");
    rd8(0, 5'h03); check(q == 8'h00, "disabled, it sets no flag");
    while (vblank) @(posedge clk); repeat (8) @(posedge clk);
    rd8(0, 5'h02); check(q[6] == 1'b1, "... and high after blanking: the level, no latch");
    wr8(0, 5'h12, 8'hC0); wr8(0, 5'h13, 8'h82);
    while (!vblank) @(posedge clk); repeat (8) @(posedge clk);
    rd8(0, 5'h03); check(q == 8'h82 && !irq_n, "enabled, the blanking's start sets ANY.SLOT and interrupts");
    wr8(0, 5'h03, 8'h82); rd8(0, 5'h03); n = q; rd8(0, 5'h02);
    check(n == 8'h00 && irq_n && q[6] == 1'b0, "the dispatcher's $03 <- $82 clears it while blanking lasts: no new edge");
    wr8(0, 5'h12, 8'h40); wr8(0, 5'h12, 8'hC0); rd8(0, 5'h03);
    check(q == 8'h82 && vblank, "disabled and enabled again inside the blanking: a new edge, the flag again");
    wr8(0, 5'h12, 8'h40); wr8(0, 5'h03, 8'h82); wr8(0, 5'h13, 8'h7F);
    // the driver's wait-for-VBL twice in a row with $12 bit 6 on and no handler (its open, before $13 enables the slot)
    wr8(0, 5'h12, 8'hC0);
    for (i = 0; i < 2; i = i + 1) begin
      wait_n = 0;
      rd8(0, 5'h02); while (q[6] == 1'b0 && wait_n < 2000000) begin rd8(0, 5'h02); wait_n = wait_n + 1; end
      rd8(0, 5'h02); while (q[6] == 1'b1 && wait_n < 2000000) begin rd8(0, 5'h02); wait_n = wait_n + 1; end
      repeat (16) @(posedge clk);           // the picture's own blanking output is a few dots behind the counter's
      check(wait_n < 2000000 && vblank, "the driver waits for VBL twice in a row: each wait ends at a blanking's start");
    end
    wr8(0, 5'h12, 8'h40); wr8(0, 5'h03, 8'hFF);
    wr8(0, 5'h13, 8'h7F);

    // 5 and 7: timing and pictures, 1 bpp then 8 bpp
    for (depth_t = 0; depth_t <= (PORTRAIT ? 2 : 3); depth_t = depth_t + (PORTRAIT ? 2 : 3)) begin
      wr8(0, 5'h10, depth_t[7:0]);
      while (vblank) @(posedge clk); while (!vblank) @(posedge clk);   // a whole frame with the depth set
      while (vblank) @(posedge clk);
      bad = 0; act = 0; fetched = 0; hs_w = 0; n = under; checking = 1; t0 = $time; dots = 0;
      while (!vblank) begin @(posedge clk_vid); if (ce_pix) dots = dots + 1; end
      while (vblank) begin @(posedge clk_vid); if (ce_pix) dots = dots + 1; end
      t1 = $time; checking = 0;
      @(posedge clk_vid); @(posedge clk_vid); dots = frame_dots;   // ce to ce, vertical blanking's fall to the next
      $display("      %0d bpp: %0d dots a frame, %0d displayed, %0d wrong, %0d longs fetched, %0d underflows, HS %0d dots in all",
               1 << depth_t, dots, act, bad, fetched, under - n, hs_w);
      check(dots == HT * VT, PORTRAIT ? "a frame is 832 x 918 dots" : RGB12 ? "a frame is 640 x 407 dots" : "a frame is 864 x 525 dots");
      check(act == HA * VV, PORTRAIT ? "640 x 870 displayed" : RGB12 ? "512 x 384 displayed" : "640 x 480 displayed");
      check(bad == 0, "every dot is its CLUT entry");
      check(under == n, "the FIFO never ran dry");
      check(hs_w == HSW * VT, PORTRAIT ? "HS is 80 dots a line" : RGB12 ? "HS is 32 dots a line" : "HS is 64 dots a line");
      fr = 1.0e9 / (t1 - t0);
      if (depth_t == 0) begin
        $display("      %0.3f Hz", fr);
        check(PORTRAIT ? (fr > 74.75 && fr < 75.05) : RGB12 ? (fr > 60.10 && fr < 60.20) : (fr > 66.45 && fr < 66.75),
              PORTRAIT ? "75.0 Hz (less clk_vid's 0.24 %)" : RGB12 ? "60.15 Hz" : "66.67 Hz (less clk_vid's 0.24 %)");
      end
    end

    // 8: the 60.15 Hz tick (C16M here is clk/4: 12.5 MHz, so TICK clocks are 20.8 ms)
    while (tick_n) @(posedge clk); t0 = $time; while (!tick_n) @(posedge clk);
    while (tick_n) @(posedge clk); t1 = $time;
    check((t1 - t0) == 260469 * 80, "the tick is TICK C16M clocks apart");

    if (fails == 0) $display("==== PASS: %0d checks - the RBV as the plan's THE RBV", pass);
    else $display("==== FAIL: %0d failures, %0d passes", fails, pass);
    $finish;
  end

  // VS width, separately: 3 lines
  integer vs_dots = 0; reg vs_seen = 0;
  always @(posedge clk_vid) if (ce_pix) begin
    if (!vs_n) vs_dots = vs_dots + 1;
    if (vs_n && !vs_q && !vs_seen) begin
      vs_seen = 1;
      if (vs_dots != 3 * HT) begin fails = fails + 1; $display("FAIL: VS is %0d dots, not 3 lines", vs_dots); end
      else pass = pass + 1;
    end
    vs_q = vs_n;
  end
endmodule
