// iicx_power.v - the IIcx's soft power: /POWEROFF (VIA2 PB2) low turns the machine off 2 ms later,
// however short the pulse (A/UX on the IIci gives a few microseconds), until the Power key or the OSD's
// reset; with the rear switch locked on, it restarts instead.

`timescale 1ns/1ps

module iicx_power #(
  parameter DELAY = 62669              // 2 ms of clk_sys (31.3344 MHz)
) (
  input      clk,
  input      running,                  // the machine out of reset
  input      poweroff_req,             // VIA2 PB2 driven low
  input      locked,                   // the rear switch locked on
  input      power_key,                // one clock: the Power key pressed
  input      reset_req,                // the OSD's or the button's reset
  output reg off = 0,
  output reg restart = 0
);
  reg [16:0] dly = 0;
  reg        pend = 0;                 // /POWEROFF seen: the supply is on its way down
  always @(posedge clk) begin
    restart <= 0;
    if (!running || off) begin pend <= 0; dly <= 0; end
    else if (pend || poweroff_req) begin
      pend <= 1;
      if (dly == DELAY) begin
        if (locked) restart <= 1; else off <= 1;
        dly <= 0; pend <= 0;
      end else dly <= dly + 1'd1;
    end
    if (off && (power_key || reset_req)) off <= 0;
  end
endmodule
