// tb_mt32_lcd - the MT32-pi's LCD overlay (rtl/mt32_lcd_overlay.v), SE30_PLAN.md 15.6:
// Off passes the picture; On composites inside the box only; Auto shows on
// an update and drops TIMEOUT clocks after the last one, a later update
// restarting the time; the compositing keeps the picture's top six bits
// shifted down and puts the LCD pixel in the top two.  +PLANT passes the
// wrong mode (On where Auto is asked): the bench must FAIL.
`timescale 1ns/1ps
module tb_mt32_lcd;
  reg clk = 0; always #16 clk = !clk;
  reg  [1:0] mode = 0;
  reg        en = 0, pix = 0, upd = 0;
  reg [23:0] rin = 24'hA5C3F0;
  wire [23:0] rout;
  wire [1:0] m = ($test$plusargs("PLANT") && mode == 2'd2) ? 2'd1 : mode;
  mt32_lcd_overlay #(.TIMEOUT(100)) dut (.clk(clk), .mode(m), .lcd_en(en), .lcd_pix(pix),
    .lcd_update(upd), .rgb_in(rin), .rgb_out(rout));
  integer np = 0, nf = 0;
  task chk(input ok, input [8*80-1:0] w); begin if (ok) np = np + 1; else begin nf = nf + 1; $display("FAIL %0s", w); end end endtask
  task clks(input integer n); integer k; begin for (k = 0; k < n; k = k + 1) @(posedge clk); #1; end endtask
  wire [23:0] dim0 = {2'b00, rin[23:18], 2'b00, rin[15:10], 2'b00, rin[7:2]};
  wire [23:0] dim1 = {2'b11, rin[23:18], 2'b11, rin[15:10], 2'b11, rin[7:2]};
  initial begin
    clks(3);
    mode = 0; en = 1; pix = 1; clks(3);
    chk(rout === rin, "Off: the picture passes inside the box");
    mode = 1; clks(3);
    chk(rout === dim1, "On: LCD pixel 1 in the top two bits, the picture shifted down");
    pix = 0; #1; chk(rout === dim0, "On: LCD pixel 0");
    en = 0; #1; chk(rout === rin, "On: outside the box the picture passes");
    en = 1; mode = 2; clks(3);
    chk(rout === rin, "Auto: hidden before any update");
    upd = ~upd; clks(3);
    chk(rout === dim0, "Auto: shown after an update");
    clks(60); upd = ~upd; clks(60);
    chk(rout === dim0, "Auto: a later update restarts the time (120 clocks after the first)");
    clks(50);
    chk(rout === rin, "Auto: dropped after TIMEOUT");
    mode = 0; clks(3); chk(rout === rin, "Off again");
    $display("tb_mt32_lcd: %0d checks passed, %0d failed", np, nf);
    if (nf == 0) $display("==== PASS"); else $display("==== FAIL");
    $finish;
  end
endmodule
