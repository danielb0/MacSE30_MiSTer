// tb_midi - the virtual MIDI interface (rtl/midi_iface.v) on the SCC's
// channel A (rtl/se30_scc.v, se30_scc_chan.v), programmed exactly as the
// Apple MIDI Driver 2.0.1 / 2.0.2 programs it (SE30_PLAN.md 15.2; CODE 1
// +$0D96-+$0EEE).  SE30_PLAN.md 15.4.
//
// For each of the OSD's three interface clocks, with the driver's matching
// WR4 (x16 / x32 / x64):
//   a  the driver's init, access by access
//   b  transmit: three bytes (a Note On) on the UART's TxD, decoded by the
//      bench at 31,250 baud; the five-bit low run of $90 measured (160 us);
//      the MT32-pi's MIDI in carries the same line
//   c  receive: bytes at 31,250 from the UART and from the MT32-pi's
//      return, read from the FIFO
//   d  no External/Status interrupt from the clock on /CTS (RR3A D3)
// Then: PPP mode (HSKi idle, TxD and RxD through), the UART off (an empty
// port), "Use MT32-pi" off.  +PLANT sets a mismatched clock (the OSD at
// 2 MHz, the driver at x32): the bench must FAIL.

`timescale 1ns/1ps

module tb_midi;

  reg clk = 0;
  always #15.958 clk = !clk;                       // 31.3344 MHz
  reg c16_en = 0;
  always @(posedge clk) c16_en <= !c16_en;
  reg [6:0] acc = 0;
  reg c3m_en = 0;
  always @(posedge clk) if (c16_en) begin
    if (acc + 7'd15 >= 7'd64) begin acc <= acc + 7'd15 - 7'd64; c3m_en <= 1; end
    else begin acc <= acc + 7'd15; c3m_en <= 0; end
  end

  reg reset_n = 0;
  reg stb = 0, rd = 0, a1 = 0, a2 = 0;
  reg [7:0] wdata = 0;
  wire [7:0] rdata;
  wire irq_n, w_req_n;
  wire a_txd, a_txd_en, a_hsko, b_txd, b_txd_en, b_hsko;
  wire scc_rxd, scc_hski;

  reg  [1:0] rate = 0;
  reg  [7:0] uart_mode = 8'd3;
  reg        uart_rxd = 1, mt32_use = 1, mt32_rxd = 1;
  wire       uart_txd, mt32_txd;

  se30_scc dut (
    .clk(clk), .c16_en(c16_en), .c3m_en(c3m_en), .reset_n(reset_n),
    .stb(stb), .rd(rd), .a1(a1), .a2(a2), .wdata(wdata), .rdata(rdata), .irq_n(irq_n),
    .vsync(1'b0), .w_req_n(w_req_n),
    .a_rxd(scc_rxd), .a_hski(scc_hski), .a_gpi(1'b0), .b_rxd(1'b1), .b_hski(1'b1), .b_gpi(1'b0),
    .a_txd(a_txd), .a_txd_en(a_txd_en), .a_hsko(a_hsko), .b_txd(b_txd), .b_txd_en(b_txd_en), .b_hsko(b_hsko)
  );
  midi_iface mi (
    .clk(clk), .rate(rate), .uart_mode(uart_mode),
    .scc_txd(a_txd), .scc_txd_en(a_txd_en), .scc_rxd(scc_rxd), .scc_hski(scc_hski),
    .uart_rxd(uart_rxd), .uart_txd(uart_txd),
    .mt32_use(mt32_use), .mt32_rxd(mt32_rxd), .mt32_txd(mt32_txd)
  );

  integer npass = 0, nfail = 0;
  task chk (input ok, input [8*96-1:0] what);
    begin
      if (ok) npass = npass + 1;
      else begin nfail = nfail + 1; $display("FAIL %0s", what); end
    end
  endtask
  task chk8 (input [7:0] got, input [7:0] want, input [8*80-1:0] what);
    begin
      if (got === want) npass = npass + 1;
      else begin nfail = nfail + 1; $display("FAIL %0s: got %02h want %02h", what, got, want); end
    end
  endtask

  // the bus, as GLUE runs it (tb_se30_scc)
  integer hold = 34;
  task c16 (input integer n);
    integer k; begin for (k = 0; k < n; k = k + 1) begin @(posedge clk); while (!c16_en) @(posedge clk); end end
  endtask
  task acc_cycle (input r, input ch_a, input dc, input [7:0] d, output [7:0] q);
    begin
      @(posedge clk); while (!c16_en) @(posedge clk);
      #1 stb = 1; rd = r; a1 = ch_a; a2 = dc; wdata = d;
      @(posedge clk); #1 stb = 0;
      c16(2); q = rdata;
      c16(hold);
    end
  endtask
  reg [7:0] q;
  task us (input integer n); c16(n * 16); endtask
  task cw (input ch_a, input [7:0] d); acc_cycle(0, ch_a, 0, d, q); endtask
  task cr (input ch_a, output [7:0] v); acc_cycle(1, ch_a, 0, 8'h00, v); endtask
  task dw (input ch_a, input [7:0] d); acc_cycle(0, ch_a, 1, d, q); endtask
  task dr (input ch_a, output [7:0] v); acc_cycle(1, ch_a, 1, 8'h00, v); endtask
  task wreg (input ch_a, input [3:0] r, input [7:0] v);
    begin
      if (r != 0) cw(ch_a, (r >= 8) ? (8'h08 | {5'd0, r[2:0]}) : {4'd0, r});
      cw(ch_a, v);
    end
  endtask
  task rreg (input ch_a, input [3:0] r, output [7:0] v);
    begin
      if (r != 0) cw(ch_a, (r >= 8) ? (8'h08 | {5'd0, r[2:0]}) : {4'd0, r});
      cr(ch_a, v);
    end
  endtask

  // ------------------------------------------------------------ the driver's init (CODE 1 +$0E62)
  task driver_init (input [7:0] wr4);
    begin
      wreg(1, 9, 8'h82);             // channel A reset, NV
      #33_000_000;                   // Delay(2): two ticks
      wreg(1, 11, 8'h28);            // Rx and Tx clocks = /TRxC
      wreg(1, 4, wr4);               // x16 / x32 / x64, 1 stop
      wreg(1, 3, 8'hC1);
      wreg(1, 5, 8'h6A);
      wreg(1, 1, 8'h13);
      wreg(1, 15, 8'h08);
      cw(1, 8'h00); cw(1, 8'h10);    // clr.b then $10: Reset Ext/Status
      wreg(1, 9, 8'h0A);             // MIE, NV
      wreg(1, 14, 8'h04);
    end
  endtask

  // ------------------------------------------------------------ the bench's UART, 31,250 baud
  localparam real BIT = 32000.0;     // ns
  // decode one byte from a line: wait for the start bit's edge, sample mid-bit
  task rx_line (input integer which, output [7:0] b, output ok, output real t0);
    integer k; reg v; begin
      ok = 1;
      if (which == 0) @(negedge uart_txd); else @(negedge mt32_txd);
      t0 = $realtime;
      #(BIT / 2);
      v = (which == 0) ? uart_txd : mt32_txd; if (v !== 1'b0) ok = 0;
      for (k = 0; k < 8; k = k + 1) begin
        #(BIT); b[k] = (which == 0) ? uart_txd : mt32_txd;
      end
      #(BIT); v = (which == 0) ? uart_txd : mt32_txd; if (v !== 1'b1) ok = 0;
    end
  endtask
  task rx_line2 (output [7:0] b, output ok);
    integer k; begin
      ok = 1;
      @(negedge mt32_txd);
      #(BIT / 2); if (mt32_txd !== 1'b0) ok = 0;
      for (k = 0; k < 8; k = k + 1) begin #(BIT); b[k] = mt32_txd; end
      #(BIT); if (mt32_txd !== 1'b1) ok = 0;
    end
  endtask
  task tx_line (input integer which, input [7:0] b);
    integer k; begin
      if (which == 0) uart_rxd = 0; else mt32_rxd = 0;
      #(BIT);
      for (k = 0; k < 8; k = k + 1) begin
        if (which == 0) uart_rxd = b[k]; else mt32_rxd = b[k];
        #(BIT);
      end
      if (which == 0) uart_rxd = 1; else mt32_rxd = 1;
      #(BIT);
    end
  endtask

  // the low run of $90 (start + four 0 bits = 160 us), on the UART's TxD
  real tf, tr;
  always @(negedge uart_txd) tf = $realtime;
  always @(posedge uart_txd) tr = $realtime;

  reg  [7:0] v, got [0:2], got_m [0:2];
  reg        ok, okm;
  real       t0, t1, run0;
  integer    i, j1, j2, j3, pass_no;
  reg  [7:0] bt, bm;
  reg  [1:0] osd [0:2];
  reg  [7:0] w4  [0:2];
  reg  [8*12-1:0] nm [0:2];
  reg  [7:0] msg [0:2];
  reg        plant;

  // the clock's rate, measured over 1 ms
  integer    nedge; real tm0;
  always @(posedge scc_hski) nedge = nedge + 1;

  initial $display("increments: 1 MHz %0d, 0.5 MHz %0d, 2 MHz %0d", mi.INC_1M, mi.INC_05M, mi.INC_2M);

  initial begin
    plant = $test$plusargs("PLANT");
    osd[0] = 2'd0; w4[0] = 8'h84; nm[0] = "1 MHz x32";
    osd[1] = 2'd1; w4[1] = 8'h44; nm[1] = "0.5 MHz x16";
    osd[2] = 2'd2; w4[2] = 8'hC4; nm[2] = "2 MHz x64";
    msg[0] = 8'h90; msg[1] = 8'h3C; msg[2] = 8'h7F;
    #1000; reset_n = 1; c16(10);

    for (pass_no = 0; pass_no < 3; pass_no = pass_no + 1) begin
      rate = plant ? 2'd2 : osd[pass_no]; uart_mode = 8'd3; mt32_use = 1;
      $display("-- %0s%0s", nm[pass_no], plant ? " (PLANT: the OSD at 2 MHz)" : "");
      nedge = 0; tm0 = $realtime; #1_000_000;
      chk((nedge > 0.99 * (rate == 1 ? 500 : rate == 2 ? 2000 : 1000)) &&
          (nedge < 1.01 * (rate == 1 ? 500 : rate == 2 ? 2000 : 1000)), "a the clock on HSKi at the OSD's rate (+-1 %)");
      driver_init(w4[pass_no]);
      rreg(1, 3, v); chk((v & 8'h08) == 0, "a RR3A: no Ext/Status pending after the init");

      // b: transmit
      fork
        begin
          for (j1 = 0; j1 < 3; j1 = j1 + 1) begin
            rreg(1, 0, v);
            while (!v[2]) rreg(1, 0, v);          // Tx buffer empty
            dw(1, msg[j1]);
          end
        end
        begin
          for (j2 = 0; j2 < 3; j2 = j2 + 1) begin
            rx_line(0, bt, ok, t0); got[j2] = bt;
            chk(ok, "b start and stop bits on the UART's TxD");
          end
        end
        begin
          for (j3 = 0; j3 < 3; j3 = j3 + 1) begin rx_line2(bm, okm); got_m[j3] = bm; end
        end
        begin
          @(negedge uart_txd); t1 = $realtime; @(posedge uart_txd); run0 = $realtime - t1;
        end
      join
      for (i = 0; i < 3; i = i + 1) begin
        chk8(got[i], msg[i], "b byte on the UART's TxD");
        chk8(got_m[i], msg[i], "b byte on the MT32-pi's MIDI in");
      end
      $display("   $90's low run %0.2f us (160 us)", run0 / 1000.0);
      chk(run0 > 160000.0 * 0.99 && run0 < 160000.0 * 1.01, "b $90's five-bit low run = 160 us (+-1 %)");

      // c: receive, from the UART and then the MT32-pi
      tx_line(0, 8'hF8); us(20);
      rreg(1, 0, v); chk(v[0], "c a byte from the UART is in the FIFO");
      dr(1, v); chk8(v, 8'hF8, "c the byte from the UART");
      tx_line(1, 8'h91); us(20);
      rreg(1, 0, v); chk(v[0], "c a byte from the MT32-pi is in the FIFO");
      dr(1, v); chk8(v, 8'h91, "c the byte from the MT32-pi");
      rreg(1, 1, v); chk((v & 8'h70) == 0, "c RR1: no parity, overrun or framing error");

      // d
      rreg(1, 3, v); chk((v & 8'h08) == 0, "d RR3A: no Ext/Status interrupt from the clock on /CTS");
      c16(200);
    end

    if (!plant) begin
      // PPP: HSKi idle, the line through
      uart_mode = 8'd1; #100_000;
      chk(scc_hski === 1'b1, "e PPP: HSKi idle (1)");
      uart_rxd = 0; #100; chk(scc_rxd === 1'b0, "e PPP: RxD from the UART"); uart_rxd = 1;
      mt32_rxd = 0; #100; chk(scc_rxd === 1'b1, "e PPP: the MT32-pi's return not merged"); mt32_rxd = 1;
      chk(mt32_txd === 1'b1, "e PPP: the MT32-pi's MIDI in idle");
      // off: an empty port
      uart_mode = 8'd0; #100;
      uart_rxd = 0; #100; chk(scc_rxd === 1'b1 && uart_txd === 1'b1 && scc_hski === 1'b1, "f UART off: the port is empty"); uart_rxd = 1;
      // MIDI with "Use MT32-pi" off
      uart_mode = 8'd3; mt32_use = 0; #100;
      mt32_rxd = 0; #100; chk(scc_rxd === 1'b1 && mt32_txd === 1'b1, "g Use MT32-pi off: its lines idle"); mt32_rxd = 1;
    end

    $display("tb_midi: %0d checks passed, %0d failed", npass, nfail);
    if (nfail == 0) $display("==== PASS"); else $display("==== FAIL");
    $finish;
  end

  initial begin #300_000_000; $display("TIMEOUT"); $display("==== FAIL"); $finish; end

endmodule
