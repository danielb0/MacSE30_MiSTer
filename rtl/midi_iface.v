// midi_iface - a virtual MIDI interface on the modem port (SE30_PLAN.md 15).
//
// The Apple MIDI Driver (2.0.1 and 2.0.2, plan 15.2) clocks both halves of
// SCC channel A from /TRxC (WR11 = $28), which the board ties to HSKi, at
// x16 / x32 / x64 for a 0.5 / 1 / 2 MHz interface: 31,250 baud each.  So the
// interface supplies its clock on HSKi: a phase accumulator on clk (CLK_HZ),
// exact on average, one clk of jitter against a 32 us bit.
//
// Present while the OSD's UART mode is MIDI (hps_io uart_mode 3).  TxD, while
// /RTS is low, goes to the HPS UART (MidiLink: USB MIDI, its synths) and to
// the MT32-pi; RxD takes the UART and, in MIDI mode only, the MT32-pi's
// return (an unconditional merge broke PPP and the console on the LC and
// Quadra cores).  Outside MIDI mode HSKi is idle (1, an empty port) and
// TxD/RxD reach the UART for PPP and the console (untested, FUTURE
// ADDITIONS 15); with the UART off the port is empty.

`timescale 1ns/1ps

module midi_iface #(
  parameter CLK_HZ = 31334400         // clk's rate: the SE/30 and IIcx
) (
  input            clk,
  input      [1:0] rate,               // the OSD: 0 = 1 MHz, 1 = 0.5 MHz, 2 = 2 MHz
  input      [7:0] uart_mode,          // hps_io: 0 none, 1 PPP, 2 console, 3 MIDI
  input            scc_txd,            // channel A TxD
  input            scc_txd_en,         // channel A TxD enable (/RTS low)
  output           scc_rxd,            // channel A RxD
  output           scc_hski,           // channel A HSKi (/CTS and /TRxC)
  input            uart_rxd,
  output           uart_txd,
  input            mt32_use,           // an MT32-pi is fitted and "Use MT32-pi" = Yes
  input            mt32_rxd,           // the MT32-pi's MIDI return
  output           mt32_txd            // to the MT32-pi's MIDI in
);

  wire midi_mode = (uart_mode == 8'd3);
  wire port_txd  = scc_txd_en ? scc_txd : 1'b1;

  // increment = f / CLK_HZ x 2^32, rounded (31.3344 MHz: 137,068,758 for 1 MHz)
  localparam [63:0] INC_1M  = ((64'd1000000 << 32) + CLK_HZ / 2) / CLK_HZ;
  localparam [63:0] INC_05M = ((64'd500000  << 32) + CLK_HZ / 2) / CLK_HZ;
  localparam [63:0] INC_2M  = ((64'd2000000 << 32) + CLK_HZ / 2) / CLK_HZ;
  reg [31:0] nco = 32'd0;
  always @(posedge clk)
    nco <= nco + ((rate == 2'd1) ? INC_05M[31:0] : (rate == 2'd2) ? INC_2M[31:0] : INC_1M[31:0]);

  assign scc_hski = midi_mode ? nco[31] : 1'b1;
  assign uart_txd = (uart_mode != 8'd0) ? port_txd : 1'b1;
  assign mt32_txd = (midi_mode && mt32_use) ? port_txd : 1'b1;
  assign scc_rxd  = ((uart_mode != 8'd0) ? uart_rxd : 1'b1) &
                    ((midi_mode && mt32_use) ? mt32_rxd : 1'b1);

endmodule
