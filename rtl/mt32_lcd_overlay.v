// mt32_lcd_overlay - the MT32-pi's LCD over the picture (SE30_PLAN.md 15.6).
//
// sys/mt32pi.sv keeps the Pi's display and gives, on CLK_VIDEO, the box
// (lcd_en) and the pixel (lcd_pix).  The OSD's "MT32-pi display": Off; On
// (always shown); Auto (shown while the Pi updates its display - each update
// toggles lcd_update - and dropped TIMEOUT clocks after the last one).
// Inside the box the picture keeps its top six bits, shifted down, and the
// LCD pixel fills the top two: the ao486 / MacLC475 compositing.

`timescale 1ns/1ps

module mt32_lcd_overlay #(
  parameter TIMEOUT = 60_000_000       // ~2 s at the video clock (30-31 MHz)
) (
  input            clk,                // CLK_VIDEO
  input      [1:0] mode,               // the OSD: 0 Off, 1 On, 2 Auto
  input            lcd_en,
  input            lcd_pix,
  input            lcd_update,
  input     [23:0] rgb_in,
  output    [23:0] rgb_out
);

  reg        shown = 1'b0;
  reg        upd_q = 1'b0;
  reg [31:0] to = 32'd0;
  always @(posedge clk) begin
    upd_q <= lcd_update;
    if (to != 0) to <= to - 32'd1;
    if (mode == 2'd1) shown <= 1'b1;
    else if (mode != 2'd2) shown <= 1'b0;
    else if (upd_q != lcd_update) begin shown <= 1'b1; to <= TIMEOUT; end
    else if (to == 0) shown <= 1'b0;
  end

  wire box = shown && lcd_en;
  assign rgb_out = box ? {{2{lcd_pix}}, rgb_in[23:18], {2{lcd_pix}}, rgb_in[15:10], {2{lcd_pix}}, rgb_in[7:2]}
                       : rgb_in;

endmodule
