//============================================================================
//  Macintosh SE/30 for MiSTer
//
//  The framework shell (SE30_PLAN.md 3.5): the PLL, hps_io, the reset, the
//  two ROM downloads and the SDRAM controller around rtl/se30_machine.v,
//  which is the logic board.  Written from Template_MiSTer's emu shell;
//  the reset and download rules are MacLC_MiSTer's lessons, re-implemented.
//
//  Copyright (C) 2026 Daniel Baum
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//============================================================================

module emu
(
	`include "sys/emu_ports.vh"
);

///////// Default values for ports not used in this core /////////

assign ADC_BUS  = 'Z;
assign {UART_RTS, UART_DTR} = 0;      // USER_OUT and UART_TXD: MIDI (plan 15.3)
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign {DDRAM_CLK, DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE, DDRAM_RD, DDRAM_WE} = '0;

assign VGA_SL = 0;
assign VGA_F1 = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

// silent until the ASC section
// the ASC (plan 11.3): signed PCM, left FIFO A / voices 0+1, right B / 2+3
wire [15:0] asc_audio_l, asc_audio_r;
assign AUDIO_S = 1;
wire [15:0] mix_audio_l, mix_audio_r;      // the ASC and the MT32-pi (plan 15.3)
assign AUDIO_L = mix_audio_l;
assign AUDIO_R = mix_audio_r;
assign AUDIO_MIX = 0;

// LED_DISK: the internal drive's motor, under THE MACHINE
assign LED_POWER = 0;
assign LED_USER  = ioctl_download;
assign BUTTONS   = 0;

//////////////////////////////////////////////////////////////////

`include "build_id.v"

// The external floppy drive (plan 5.14) is a build option (plan 10.4 item
// 3, compile 37): define SE30_EXT_DRIVE for the second FDHD on the DB-19,
// its OSD mount, its image loader and track encoder.  Without it the
// machine has the internal drive alone, as Daniel's LC core does, and the
// logic goes to the features still to build.  The benches (sim/machine,
// sim/gcrread) instantiate se30_machine with EXT_DRIVE = 1 regardless.
// `define SE30_EXT_DRIVE
`ifdef SE30_EXT_DRIVE
localparam EXT_DRIVE = 1;
`else
localparam EXT_DRIVE = 0;
`endif

// The measurement probes PSCT (the Disk figure, plan 10.4 item 3), PFPU and
// PPRF (the Math figure, item 4) are a build option: define
// SE30_PERF_PROBES to build them and their counters.  Their questions are
// answered, so they are left out and their logic goes to the features
// still to build; define this again if Disk or Math needs another look.
// The rest of the deck (USE_DBG_PROBES in MacSE30.qsf) is unaffected.
// `define SE30_PERF_PROBES
`ifdef SE30_PERF_PROBES
localparam PERF_PROBES = 1;
`else
localparam PERF_PROBES = 0;
`endif

// PBER, the probe of the last four bus-error exceptions (KNOWN ISSUES 8;
// about 1,405 ALMs), is a build option too: define SE30_PBER for it (with
// USE_DBG_PROBES).  Off by default (Daniel, 2026-10-07); a debug build that
// needs it can leave other probes out to make room.
// `define SE30_PBER
`ifdef SE30_PBER
localparam PBER = 1;
`else
localparam PBER = 0;
`endif
// The bus-error trace (KNOWN ISSUES 20; dbg_probes.sv's g_btrace, about 4
// M10K and little logic) is a build option: define SE30_BTRACE in the qsf
// for a debug build, as SE30_CARD_PROBE is.
`ifdef SE30_BTRACE
localparam BTRACE = 1;
`else
localparam BTRACE = 0;
`endif
// A lean probe deck (2026-10-14, KNOWN ISSUES 20): define SE30_LEAN_PROBES in
// the qsf to keep only PBLD, the peek/poke and the opt-in groups, freeing
// room for a debug build on a full device.
`ifdef SE30_LEAN_PROBES
localparam LEAN = 1;
`else
localparam LEAN = 0;
`endif
// The format $A replay trace (KNOWN ISSUES 20, 2026-10-15; dbg_rtrace.v, 8
// M10K and a few hundred ALMs): define SE30_RTRACE in the qsf for a debug
// build, with SE30_LEAN_PROBES and without SE30_BTRACE to stay in the device.
`ifdef SE30_RTRACE
localparam RTRACE = 1;
`else
localparam RTRACE = 0;
`endif
// The jump-to-low-memory trace (KNOWN ISSUES 22, 2026-10-16; dbg_jtrace.v, 10
// M10K): define SE30_JTRACE in the qsf for a debug build, with
// SE30_LEAN_PROBES.
`ifdef SE30_JTRACE
localparam JTRACE = 1;
`else
localparam JTRACE = 0;
`endif
// The CPU's probes in a lean deck (2026-10-15): define SE30_LEAN_CPU with
// SE30_LEAN_PROBES to keep PIFA, PLAS, PSTA, PEXC, PTRP and PFLN.
`ifdef SE30_LEAN_CPU
localparam LEAN_CPU = 1;
`else
localparam LEAN_CPU = 0;
`endif

// The CD-ROM (plan Section 12): an AppleCD SC at SCSI ID 3 on hps_io slot
// 4, data only (no CD audio, so no CUE/BIN/CHD: flat ISO and Toast images,
// which Main serves on its generic path).  Define SE30_NO_CDROM to build
// without it.  Toast is the first thing to drop if the logic runs short
// (Daniel, 2026-10-06) - it costs only the OSD's extension list.
// `define SE30_NO_CDROM
`ifdef SE30_NO_CDROM
localparam CDROM_EN = 0;
`else
localparam CDROM_EN = 1;
`endif

// The Macintosh IIcx build (plan Section 14): MacIIcx.qsf defines MACIICX.
// The same machine with the Macintosh II Video Card in NuBus slot $9 in
// place of the built-in 1-bit screen, the IIcx's identity lines, its own
// menu name (games/MACIICX, its own settings) and the card's ROM as
// boot3.rom.
`ifdef MACIICX
localparam IICX = 1;
`else
localparam IICX = 0;
`endif

localparam CONF_STR = {
`ifdef MACIICX
	"MACIICX;UART57600:38400:19200:9600,MIDI;",
`else
	"MACSE30;UART57600:38400:19200:9600,MIDI;",
`endif
	// The menu (backlog item 11, 2026-12-22; the layout of Meauxdal's LC 475 core): the media, the
	// machine, then the Audio & Video and Advanced pages; "Changes pending" shows while a setting that is
	// taken at reset (Memory, the IIcx's Model, Wipe PRAM) differs from the running machine's.  No status bit moved.
	"-;",
	"SC2,IMGVHDHDA,Mount SCSI-0;",
	"SC3,IMGVHDHDA,Mount SCSI-1;",
`ifndef SE30_NO_CDROM
	"SC4,ISOTO*,Mount CD-ROM;",
`endif
	"-;",
	"S0,DSKIM*DC*MO*,Mount Internal Floppy;",
`ifdef SE30_EXT_DRIVE
	"S1,DSKIM*DC*MO*,Mount External Floppy;",
`endif
	"-;",
`ifdef MACIICX
	"O[18],Model,IIcx,IIx;",
`endif
	"h0O[11:10],Memory,8 MB,16 MB;",
	"h1O[11:10],Memory,8 MB,16 MB,32 MB;",
	"h2O[11:10],Memory,8 MB,16 MB,32 MB,64 MB;",
	"-;",
	"P1,Audio & Video;",
	"P1-;",
	"P1O[2:1],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"P1O[9:8],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer;",
	"P1-;",
	"P1O[20:19],MIDI interface,1 MHz,0.5 MHz,2 MHz;",
`ifndef SE30_NO_MT32PI
	"P1O[21],Use MT32-pi,Yes,No;",
	"P1O[22],MT32-pi synth,Munt,FluidSynth;",
	"P1O[24:23],Munt ROM,MT-32 v1,MT-32 v2,CM-32L;",
	"P1O[27:25],SoundFont,0,1,2,3,4,5,6,7;",
`ifndef SE30_NO_MT32LCD
	"P1O[29:28],MT32-pi display,Off,On,Auto;",
`endif
`endif
	"P2,Advanced;",
	"P2-;",
	"P2SC5,NVR,Mount PRAM;",
	"P2T[3],Wipe PRAM (erases settings!);",
	"P2-;",
	"P2O[7:6],Mouse speed,Normal,/2,/4,/8;",
`ifdef MACIICX
	"P2O[5],Power switch,Normal,Locked on;",
`endif
	"-;",
	"R[17],Interrupt (NMI / MacsBug);",
	"-;",
	"h3-,Changes pending;",
	"R[0],Apply and reset;",
	"v,0;",
	"V,v",`BUILD_DATE
};

wire   [1:0] buttons;
wire [127:0] status;
wire  [10:0] ps2_key;
wire  [24:0] ps2_mouse;
wire  [24:0] ps2_mouse_s;                  // ps2_mouse at the OSD's "Mouse speed"
wire   [7:0] uart_mode;                    // from hps_io: 0 none, 1 PPP, 2 console, 3 MIDI (plan 15.3)
wire   [5:0] scc_port_out;                 // {A TxD, A TxD enable, A HSKo, B TxD, B TxD enable, B HSKo}
wire         midi_rxd, midi_hski;          // the modem port's RxD and HSKi (MIDI, below)
wire  [32:0] TIMESTAMP;
wire         ioctl_download, ioctl_wr;
wire  [15:0] ioctl_index;
wire  [26:0] ioctl_addr;
wire  [15:0] ioctl_dout;
wire         ioctl_wait;

// the images: S0 the internal drive's, S1 the external drive's (plan
// 5.14), 512-byte blocks, read by the loaders (plan 5.12.5) and written
// back by the SD writers (plan 5.15.5 item 6: the slot's lba is the
// writer's while it presents a block); SC2 and SC3 the SCSI disks at IDs
// 0 and 1, read and written (plan 9.5); SC4 the CD-ROM at ID 3, read only
// (plan 12.3; slot 4 is where Main's Mac family keeps its CD); SC5 the
// PRAM save image, one sector (plan 13.2).
// The data bus is shared; each client takes sd_buff_wr only under its own
// sd_ack.
wire   [5:0] img_mounted;
wire         img_readonly;
wire  [63:0] img_size;
wire  [31:0] sd_lba[6];
wire   [5:0] sd_blk_cnt[6];
wire  [15:0] sd_buff_din[6];
wire   [5:0] sd_rd, sd_wr, sd_ack;
wire         sd_buff_wr;
wire  [12:0] sd_buff_addr;
wire  [15:0] sd_buff_dout;
wire  [31:0] flp_sd_lba, flp2_sd_lba, flp_wr_lba, flp2_wr_lba;
wire         flp_sd_wr, flp2_sd_wr;
wire  [15:0] flp_sd_din, flp2_sd_din;
wire  [95:0] scsi_io_lba;
wire  [47:0] scsi_sd_buff_din;
wire   [2:0] scsi_io_rd, scsi_io_wr;
wire  [17:0] scsi_io_blk_cnt;
assign sd_lba[0]      = flp_sd_wr  ? flp_wr_lba  : flp_sd_lba;
assign sd_lba[1]      = flp2_sd_wr ? flp2_wr_lba : flp2_sd_lba;
assign sd_lba[2]      = scsi_io_lba[31:0];
assign sd_lba[3]      = scsi_io_lba[63:32];
assign sd_lba[4]      = scsi_io_lba[95:64];
assign sd_lba[5]      = 32'd0;                   // the PRAM image: one sector
assign sd_blk_cnt[0]  = 6'd0;
assign sd_blk_cnt[1]  = 6'd0;
assign sd_blk_cnt[2]  = scsi_io_blk_cnt[5:0];    // a SCSI write request's sectors - 1 (plan 10.4 item 3)
assign sd_blk_cnt[3]  = scsi_io_blk_cnt[11:6];
assign sd_blk_cnt[4]  = 6'd0;                    // the CD: reads, one sector a request
assign sd_blk_cnt[5]  = 6'd0;
assign sd_buff_din[0] = flp_sd_din;
assign sd_buff_din[1] = flp2_sd_din;
assign sd_buff_din[2] = scsi_sd_buff_din[15:0];
assign sd_buff_din[3] = scsi_sd_buff_din[31:16];
assign sd_buff_din[4] = scsi_sd_buff_din[47:32];
assign sd_buff_din[5] = pram_sd_din;
assign sd_rd[4:2]     = scsi_io_rd;
assign sd_rd[5]       = pram_sd_rd;
assign sd_wr          = {pram_sd_wr, 1'b0, scsi_io_wr[1:0], flp2_sd_wr, flp_sd_wr};   // the CD never writes

wire [15:0] sdram_sz;                   // the fitted module (the memory option, below)
wire [15:0] menumask;

hps_io #(.CONF_STR(CONF_STR), .WIDE(1), .VDNUM(6)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(),

	.buttons(buttons),
	.status(status),
	.status_menumask(menumask),
	.sdram_sz(sdram_sz),

	.ps2_key(ps2_key),
	.ps2_mouse(ps2_mouse),
	.TIMESTAMP(TIMESTAMP),

	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba(sd_lba),
	.sd_blk_cnt(sd_blk_cnt),
	.sd_rd(sd_rd),
	.sd_wr(sd_wr),
	.sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(sd_buff_din),
	.sd_buff_wr(sd_buff_wr),

	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait),

	.uart_mode(uart_mode)
);

///////////////////////   CLOCKS   ///////////////////////////////
// One PLL (rtl/pll, plan 3.2, 3.8 item 18): clk_sys is 2 x C16M = 31.3344
// MHz, the board's own oscillator; clk_mem is 3 x clk_sys for the SDRAM,
// phase-locked; clk_sdc, clk_capa and clk_capb are clk_mem shifted by
// +1.064, -0.266 and -2.261 ns - the SDRAM chip's clock and the two
// read-data captures (rtl/se30_sdram.v's header).  phi1 and phi2 mark
// C16M's edges, one clk_sys each, alternating.

wire clk_sys, clk_mem, clk_sdc, clk_capa, clk_capb, pll_locked;
wire clk_k;                 // SE30_KCLK only: the CPU kernel's clock (below)
// The IIcx card's dot clock, clk_pix: the book's 30.24 MHz (864 x 525 at
// 66.67 Hz) as near as the main PLL gives it - 30.2153 MHz, its sixth
// output (rtl/pll; -0.082 %, the card's frame 66.61 Hz).  A PLL of its own
// (rtl/pll_vid, 2026-10-09 to 10-23) was exact but could not sit where
// the framework's HDMI clock switch and its reconfigured PLL need it:
// KNOWN ISSUES 24.  The SE/30 build has no card.
wire clk_pix;
`ifndef MACIICX
assign clk_pix = clk_sys;
`endif
pll pll
(
	.refclk(CLK_50M),
	.rst(0),
	.outclk_0(clk_sys),
	.outclk_1(clk_mem),
	.outclk_2(clk_sdc),
	.outclk_3(clk_capa),
	.outclk_4(clk_capb),
`ifdef SE30_KCLK
	.outclk_5(clk_k),
`elsif MACIICX
	.outclk_5(clk_pix),
`endif
	.locked(pll_locked)
);

// SE30_KCLK (branch iici, the IIci timing test; tg68k.v CLOCKING): the
// kernel runs on clk_k, the CPU clock at half clk_sys from the same PLL,
// and phi follows it: phi2 is the clk_sys clock after a clk_k rising edge
// (tk toggled at that edge, not yet copied), phi1 the clock that ends at
// the next one.
`ifdef SE30_KCLK
localparam KCLK = 1;
reg tk = 0, tk_q = 0;
always @(posedge clk_k) tk <= ~tk;
always @(posedge clk_sys) tk_q <= tk;
wire phi = tk ^ tk_q;
`else
localparam KCLK = 0;
assign clk_k = 1'b0;
reg phi = 0;
always @(posedge clk_sys) phi <= ~phi;
`endif
wire phi1 = ~phi;
wire phi2 = phi;

reg [1:0] lock_s = 0;
always @(posedge clk_sys) lock_s <= {lock_s[0], pll_locked};

///////////////////////   RESET   ////////////////////////////////
// Held from configuration until boot0.rom has been streamed (without the
// latch the CPU runs whatever the previous core left at the ROM window),
// while any download runs, until the SDRAM's power-up ladder is done, and
// on the framework's reset, the OSD's and the user button's.  The CPU's
// RESET instruction resets the peripherals, never this (the ROM executes
// RESET during boot: feeding it back is an infinite reset loop).
// Held also until the saved PRAM is in the RTC (se30_pram's ready: a load,
// no image, or its backstop), and restarted when a late load or the OSD's
// wipe asks (plan 13.2).

// The IIcx's soft power (plan 14.2 item 9, Guide ch. 6): Shut Down drives
// /POWEROFF (VIA2 PB2) low and the supply goes off 2 ms later.  Off, the
// machine is held and the screen dark until the keyboard's Power key (the
// PS/2 ACPI Power key) or the OSD's reset.  With the rear switch locked on
// (the OSD's "Power switch"), the IIcx restarts instead.  PRAM is kept, as
// the battery keeps it.
reg         machine_reset_n = 0;
wire        poweroff_req, pwr_off, pwr_restart;
reg         pwr_key_q = 0;
always @(posedge clk_sys) pwr_key_q <= ps2_key[10];
iicx_power iicx_power
(
	.clk(clk_sys), .running(machine_reset_n), .poweroff_req(poweroff_req), .locked(status[5]),
	.power_key(ps2_key[10] != pwr_key_q && ps2_key[9] && ps2_key[8] && ps2_key[7:0] == 8'h37),
	.reset_req(status[0] || buttons[1] || RESET),
	.off(pwr_off), .restart(pwr_restart)
);

reg rom_loaded = 0;
always @(posedge clk_sys) if (ioctl_download && ioctl_index[7:0] == 8'h00) rom_loaded <= 1'b1;

wire trg_hold;                         // the bus-error trigger holds the machine in reset (dbg_probes, SE30_BTRACE)
reg [15:0] rst_cnt = '1;
always @(posedge clk_sys) begin
	if (!lock_s[1] || !rom_loaded || !sdram_ready || status[0] || buttons[1] || RESET || ioctl_download || pk_hold || trg_hold ||
	    !pram_ready || pram_restart || pwr_off || pwr_restart) begin
		rst_cnt <= '1;
		machine_reset_n <= 0;
	end else if (rst_cnt != 0) rst_cnt <= rst_cnt - 1'd1;
	else machine_reset_n <= 1;
end

// The memory option (plan 13.4, FUTURE ADDITIONS 5): the SIMMs change only
// while the machine is held, as fitting them is a power-off job; the ROM
// sizes RAM afresh on every reset (plan 13.4.1), so "Reset & Apply Memory"
// is enough.  The OSD offers what the fitted module holds (hps_io's
// sdram_sz, from Main_MiSTer: [15] set, [1:0] 1/2/3 = 32/64/128 MB): 8 and
// 16 MB on a 32 MB module or an unknown one, 32 MB on 64 MB (the RAM's
// second 16 MB at SDRAM 32 MB, rtl/se30_simms.v), 64 MB on 128 MB when the
// training found its second chip clean (c1_ok: the top 16 MB live there).
// The stored choice is clamped to that, so an old setting never selects
// absent RAM.
wire        c1_ok;
wire  [1:0] mem_max = (!sdram_sz[15] || sdram_sz[1:0] < 2'd2) ? 2'd1 :
                      (sdram_sz[1:0] == 2'd2 || !c1_ok)        ? 2'd2 : 2'd3;
// menumask bit 3: a setting taken at reset differs from the running machine's - the OSD's "Changes pending"
wire        settings_pending;
assign      menumask = {12'd0, settings_pending, mem_max == 2'd3, mem_max == 2'd2, mem_max == 2'd1};
wire  [1:0] ram_osd = (status[11:10] > mem_max) ? mem_max : status[11:10];
reg   [1:0] ram_size = 0;
always @(posedge clk_sys) if (!machine_reset_n) ram_size <= ram_osd;
// The IIcx build's "Model" (backlog item 7): the IIx's identity lines, read by the ROM at start-up,
// so latched while the machine is held, as the memory is.
wire        iix_osd = IICX && status[18];
reg         iix = 0;
always @(posedge clk_sys) if (!machine_reset_n) iix <= iix_osd;
// Wipe PRAM (item 11, 2026-12-22, as Meauxdal's cores): the OSD item arms the wipe and shows "Changes
// pending"; Apply and reset (status[0]) carries it out - se30_pram zeroes the RTC's RAM, saves the zeros and
// restarts the machine, as the item did at once before.
reg         wipe_armed = 0, wipe_q = 0, apply_q = 0, pram_wipe = 0;
always @(posedge clk_sys) begin
	wipe_q <= status[3]; apply_q <= status[0]; pram_wipe <= 0;
	if (status[3] && !wipe_q) wipe_armed <= 1;
	if (status[0] && !apply_q && wipe_armed) begin wipe_armed <= 0; pram_wipe <= 1; end
end
assign      settings_pending = (ram_size != ram_osd) || (iix != iix_osd) || wipe_armed;

///////////////////////   PERSISTENT PRAM   //////////////////////
// The RTC's 256 bytes in one sector of the SC5 image (plan 13.2, the LC
// core's model): loaded when the image mounts, saved ~2 s after the Mac's
// last PRAM write and when the OSD opens, wiped from the OSD.

wire        pram_sd_rd, pram_sd_wr, pram_ready, pram_restart;
wire [15:0] pram_sd_din;
wire        pram_h_we, pram_wr;
wire  [7:0] pram_h_addr, pram_h_wdata, pram_h_raddr, pram_h_rdata;
wire [15:0] dbg_pram;

se30_pram pram (
	.clk(clk_sys), .reset(!lock_s[1]),
	.osd_open(OSD_STATUS), .wipe(pram_wipe),
	.img_mounted(img_mounted[5]), .img_present(img_size != 64'd0),
	.sd_rd(pram_sd_rd), .sd_wr(pram_sd_wr), .sd_ack(sd_ack[5]), .sd_buff_addr(sd_buff_addr[7:0]),
	.sd_buff_dout(sd_buff_dout), .sd_buff_wr(sd_buff_wr), .sd_buff_din(pram_sd_din),
	.h_we(pram_h_we), .h_addr(pram_h_addr), .h_wdata(pram_h_wdata), .h_raddr(pram_h_raddr),
	.h_rdata(pram_h_rdata), .pram_wr(pram_wr),
	.ready(pram_ready), .restart(pram_restart), .dbg(dbg_pram));

///////////////////////   ROM DOWNLOADS   ////////////////////////
// Main sends bootN.rom with index N << 6 (plan 3.4): boot0.rom, the 256 KB
// SE/30 ROM, to the SDRAM's ROM region as big-endian words; boot1.rom, the
// 8 KB declaration ROM, to the video's BRAM a byte at a time; boot2.rom,
// the ADB transceiver's program (342S0440-B, plan 6.3.4), 512 words of
// two bytes, low byte first, twelve bits used, straight into its store.
// Each word holds the HPS (ioctl_wait) until the memory has taken it.

wire boot0 = (ioctl_index[7:0] == 8'h00);
wire boot1 = (ioctl_index[7:0] == 8'h40);
wire boot2 = (ioctl_index[7:0] == 8'h80);
wire boot3 = (ioctl_index[7:0] == 8'hC0);              // the IIcx's card ROM (plan 14.2 item 6)

reg         adb_pm_we = 0;
reg   [8:0] adb_pm_waddr;
reg  [11:0] adb_pm_wdata;
always @(posedge clk_sys) begin
	adb_pm_we <= ioctl_wr && ioctl_download && boot2 && ioctl_addr[26:10] == 0;
	adb_pm_waddr <= ioctl_addr[9:1];
	adb_pm_wdata <= ioctl_dout[11:0];                  // byte 0, the low half, is the word's low byte
end

reg         dl_req = 0;
reg  [23:0] dl_addr;
reg  [15:0] dl_data;
wire        dl_ack;
reg         declrom_we = 0, dr_second = 0;
// boot3.rom, the IIcx card's declaration ROM: 4 KB, a byte at a time as
// the video ROM's (byte 0 is the low half of each HPS word); the card
// un-reverses and inverts it (plan 14.2 item 5)
reg         cardrom_we = 0, cr_second = 0;
reg  [11:0] cardrom_waddr;
reg   [7:0] cardrom_wdata, cr_hi;
always @(posedge clk_sys) begin
	cardrom_we <= 0;
	if (ioctl_wr && ioctl_download && boot3) begin
		cardrom_we <= 1; cardrom_waddr <= {ioctl_addr[11:1], 1'b0}; cardrom_wdata <= ioctl_dout[7:0];
		cr_hi <= ioctl_dout[15:8]; cr_second <= 1;
	end else if (cr_second) begin
		cardrom_we <= 1; cardrom_waddr <= {cardrom_waddr[11:1], 1'b1}; cardrom_wdata <= cr_hi; cr_second <= 0;
	end
end
reg  [12:0] declrom_waddr;
reg   [7:0] declrom_wdata, dr_hi;
assign ioctl_wait = dl_req || dr_second;

always @(posedge clk_sys) begin
	declrom_we <= 0;
	if (ioctl_wr && ioctl_download && boot0) begin
		dl_req  <= 1;
		dl_addr <= 24'hC00000 + ioctl_addr[18:1];       // word $C00000: 24 MB, above 16 MB of RAM (plan 13.4)
		dl_data <= {ioctl_dout[7:0], ioctl_dout[15:8]};   // byte 0 is the low half of the HPS word
	end else if (dl_req && dl_ack) dl_req <= 0;

	if (ioctl_wr && ioctl_download && boot1) begin
		declrom_we <= 1; declrom_waddr <= {ioctl_addr[12:1], 1'b0}; declrom_wdata <= ioctl_dout[7:0];
		dr_hi <= ioctl_dout[15:8]; dr_second <= 1;
	end else if (dr_second) begin
		declrom_we <= 1; declrom_waddr <= {declrom_waddr[12:1], 1'b1}; declrom_wdata <= dr_hi;
		dr_second <= 0;
	end
end

///////////////////////   THE FLOPPY   ///////////////////////////
// The internal drive's disk (plan 5.12.5, 5.12.5b): the loader streams the
// mounted image into SDRAM at word $800000 and says when a whole disk
// is in; the encoder lays the head's cylinder out as the ROM's formatter
// would, a bit a cell, into the track buffers the drive plays; the two
// share the SDRAM's disk port.  They run on the PLL's lock, not the
// machine's reset: a reset keeps the disk in, as it does on a Mac.

wire        flp_reset_n = lock_s[1];
wire        disk_in, img_ds, img_800k, img_tags, img_mfm, img_hd, flp_readonly, flp_loading, disk_eject;
wire  [6:0] disk_cyl, trk_cyl;
wire        trk_valid, trk_side, trk_bit;
wire [22:0] moof_bytes, moof_period;
wire [17:0] moof_cells;
wire [17:0] trk_addr;
wire        ld_req, ld_ack, en_req, en_ack;
wire [23:0] ld_addr, en_addr;
wire [15:0] ld_wdata, en_rdata;
wire        dk_req, dk_we, dk_ack;
wire [23:0] dk_addr;
// the IIcx card's VRAM above its block RAM (plan 14.3 item 4); idle in the SE/30 build
wire        vr_req, vr_we, vr_ack;
wire [22:0] vr_addr;
wire  [3:0] vr_be;
wire [31:0] vr_wdata, vr_rdata;
wire [15:0] dk_wdata, dk_rdata;
wire [15:0] ld_dbg, en_dbg;
// writing (plan 5.15, and MFM 5.16): the drive's recording and arcs, the
// decoder and the SD writer; a disk is protected only when mounted read-only
wire        disk_wprot = flp_readonly;
wire        trk_we, trk_wbit, arc_done, arc_side, arc_whole;
wire [17:0] trk_cells, arc_start, arc_end;
wire        enc_hold, enc_idle, dec_bit, ds_eff, flp_dc42;
wire [18:0] dec_addr;
wire  [5:0] hdr_addr;
wire [15:0] hdr_data;
wire [13:0] flp_blks;
wire        sector_req, moof_req, moof_commit;
wire [23:0] sector_addr, moof_addr;
wire [15:0] sector_data, moof_data;
wire [12:0] moof_lba;
wire        de_req, de_ack, wr_req, wr_ack, cm_done, cm_ready;
wire [23:0] de_addr, wr_addr;
wire [15:0] de_wdata, wr_rdata;
wire [11:0] cm_blk;
wire [31:0] de_dbg, wr_dbg;
// The external drive uses words $D00000-$EFFFFF, above the ROM at $C00000.
localparam [23:0] EXT_FLOPPY_BASE = 24'hD00000;
wire        disk2_in, img2_ds, img2_800k, img2_tags, img2_mfm, img2_hd, flp2_readonly, flp2_loading, disk2_eject;
wire  [6:0] disk2_cyl, trk2_cyl;
wire        trk2_valid, trk2_side, trk2_bit;
wire [22:0] moof2_bytes, moof2_period;
wire [17:0] moof2_cells;
wire [17:0] trk2_addr;
wire        ld2_req, ld2_ack, en2_req, en2_ack;
wire [23:0] ld2_addr, en2_addr;
wire [15:0] ld2_wdata, en2_rdata;
wire [15:0] ld2_dbg, en2_dbg, dbg_fdhd2;
wire        disk2_wprot = flp2_readonly;
wire        trk2_we, trk2_wbit, arc2_done, arc2_side, arc2_whole;
wire [17:0] trk2_cells, arc2_start, arc2_end;
wire        de2_req, de2_ack, wr2_req, wr2_ack;
wire [23:0] de2_addr, wr2_addr;
wire [15:0] de2_wdata, wr2_rdata;
wire        enc2_hold, enc2_idle, dec2_bit, ds2_eff, flp2_dc42, cm2_done, cm2_ready;
wire [18:0] dec2_addr;
wire  [5:0] hdr2_addr;
wire [15:0] hdr2_data;
wire [13:0] flp2_blks;
wire        sector2_req, moof2_req, moof2_commit;
wire [23:0] sector2_addr, moof2_addr;
wire [15:0] sector2_data, moof2_data;
wire [12:0] moof2_lba;
wire [11:0] cm2_blk;

// SE30_NO_FLOPPY (a debug build's room, Daniel 2026-10-19: "I suggest
// removing the floppy drive"): the internal drive's image chain is left out -
// no loader, encoder, decoder or SD writer - so the drive stays, always
// empty, as a machine with no disk inserted (the SWIM and the ROM's drive
// probes as built)
`ifdef SE30_NO_FLOPPY
assign flp_sd_lba   = 32'd0;
assign sd_rd[0]     = 1'b0;
assign disk_in      = 1'b0;
assign img_ds       = 1'b0;
assign img_800k     = 1'b0;
assign img_tags     = 1'b0;
assign img_mfm      = 1'b0;
assign img_hd       = 1'b0;
assign flp_readonly = 1'b0;
assign flp_loading  = 1'b0;
assign hdr_data     = 16'd0;
assign flp_dc42     = 1'b0;
assign flp_blks     = 14'd0;
assign ld_req       = 1'b0;
assign ld_addr      = 24'd0;
assign ld_wdata     = 16'd0;
assign ld_dbg       = 16'd0;
assign trk_cyl      = 7'd0;
assign trk_valid    = 1'b0;
assign trk_bit      = 1'b0;
assign moof_bytes   = 23'd0;
assign moof_period  = 23'd0;
assign moof_cells   = 18'd0;
assign dec_bit      = 1'b0;
assign enc_idle     = 1'b1;
assign en_req       = 1'b0;
assign en_addr      = 24'd0;
assign en_dbg       = 16'd0;
assign ds_eff       = 1'b0;
assign dec_addr     = 19'd0;
assign enc_hold     = 1'b0;
assign de_req       = 1'b0;
assign de_addr      = 24'd0;
assign de_wdata     = 16'd0;
assign cm_done      = 1'b0;
assign cm_blk       = 12'd0;
assign de_dbg       = 32'd0;
assign cm_ready     = 1'b0;
assign hdr_addr     = 6'd0;
assign wr_req       = 1'b0;
assign wr_addr      = 24'd0;
assign flp_wr_lba   = 32'd0;
assign flp_sd_wr    = 1'b0;
assign flp_sd_din   = 16'd0;
assign wr_dbg       = 32'd0;
`else
se30_flp_loader flp_loader
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.img_mounted(img_mounted[0]), .img_size(img_size), .img_readonly(img_readonly),
	.sd_lba(flp_sd_lba), .sd_rd(sd_rd[0]), .sd_ack(sd_ack[0]),
	.sd_buff_addr(sd_buff_addr[7:0]), .sd_buff_dout(sd_buff_dout), .sd_buff_wr(sd_buff_wr),
	.mem_req(ld_req), .mem_addr(ld_addr), .mem_wdata(ld_wdata), .mem_ack(ld_ack),
	.eject(disk_eject), .mac_reset_n(machine_reset_n),
	.disk_in(disk_in), .img_ds(img_ds), .img_800k(img_800k), .img_tags(img_tags),
	.img_mfm(img_mfm), .img_hd(img_hd),
	.moof_bytes(moof_bytes), .moof_period(moof_period),
	.readonly(flp_readonly), .loading(flp_loading),
	.hdr_addr(hdr_addr), .hdr_data(hdr_data), .is_dc42(flp_dc42), .file_blks(flp_blks),
	.dbg(ld_dbg)
);

se30_flp_encoder flp_encoder
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.disk_in(disk_in), .img_ds(ds_eff), .img_tags(img_tags), .img_800k(img_800k),
	.img_mfm(img_mfm), .img_hd(img_hd),
	.cyl(disk_cyl), .trk_cyl(trk_cyl), .trk_valid(trk_valid),
	.trk_addr(trk_addr), .trk_side(trk_side), .trk_bit(trk_bit),
	.moof_bytes(moof_bytes), .moof_cells(moof_cells),
	.arc_done(arc_done), .moof_cancel(img_mounted[0] || flp_loading || disk_wprot),
	.moof_wr_req(moof_req), .moof_wr_addr(moof_addr), .moof_wr_data(moof_data), .moof_wr_ack(de_ack),
	.moof_commit(moof_commit), .moof_lba(moof_lba), .moof_ready(cm_ready),
	.trk_we(trk_we), .trk_wbit(trk_wbit), .hold(enc_hold), .dec_addr(dec_addr), .dec_bit(dec_bit), .enc_idle(enc_idle),
	.mem_req(en_req), .mem_addr(en_addr), .mem_rdata(en_rdata), .mem_ack(en_ack),
	.dbg(en_dbg)
);

// the written cylinder back into the image, and the image back to the card (plan 5.15)
se30_flp_decoder flp_decoder
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.disk_in(disk_in), .loading(flp_loading), .write_ok(!disk_wprot),
	.img_ds(img_ds), .img_800k(img_800k), .img_tags(img_tags), .img_mfm(img_mfm), .img_hd(img_hd), .ds_eff(ds_eff),
	.arc_done(arc_done && moof_bytes == 0), .arc_side(arc_side), .arc_start(arc_start), .arc_end(arc_end),
	.arc_whole(arc_whole), .trk_cells(trk_cells), .cyl(disk_cyl),
	.dec_addr(dec_addr), .dec_bit(dec_bit), .enc_idle(enc_idle), .hold(enc_hold),
	.mem_req(sector_req), .mem_addr(sector_addr), .mem_wdata(sector_data), .mem_ack(de_ack),
	.cm_done(cm_done), .cm_blk(cm_blk), .cm_ready(cm_ready),
	.dbg(de_dbg)
);

assign de_req = moof_req || sector_req;
assign de_addr = moof_req ? moof_addr : sector_addr;
assign de_wdata = moof_req ? moof_data : sector_data;

se30_flp_sdwriter flp_sdwriter
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.img_mounted(img_mounted[0]), .loading(flp_loading), .write_ok(!disk_wprot),
	.dc42(flp_dc42), .img_tags(img_tags), .img_800k(img_800k), .file_blks(flp_blks),
	.moof(moof_bytes != 0),
	.cm_done(moof_commit || cm_done), .cm_blk(moof_commit ? moof_lba : {1'b0, cm_blk}), .cm_ready(cm_ready),
	.flush_req(disk_eject),
	.hdr_addr(hdr_addr), .hdr_data(hdr_data),
	.mem_req(wr_req), .mem_addr(wr_addr), .mem_rdata(wr_rdata), .mem_ack(wr_ack),
	.sd_lba(flp_wr_lba), .sd_wr(flp_sd_wr), .sd_ack(sd_ack[0]),
	.sd_buff_addr(sd_buff_addr[7:0]), .sd_buff_din(flp_sd_din),
	.busy(), .dbg(wr_dbg)
);
`endif

generate if (EXT_DRIVE) begin : ext   // the external drive's chain (the option above)
se30_flp_loader #(.BASE(EXT_FLOPPY_BASE)) flp2_loader
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.img_mounted(img_mounted[1]), .img_size(img_size), .img_readonly(img_readonly),
	.sd_lba(flp2_sd_lba), .sd_rd(sd_rd[1]), .sd_ack(sd_ack[1]),
	.sd_buff_addr(sd_buff_addr[7:0]), .sd_buff_dout(sd_buff_dout), .sd_buff_wr(sd_buff_wr),
	.mem_req(ld2_req), .mem_addr(ld2_addr), .mem_wdata(ld2_wdata), .mem_ack(ld2_ack),
	.eject(disk2_eject), .mac_reset_n(machine_reset_n),
	.disk_in(disk2_in), .img_ds(img2_ds), .img_800k(img2_800k), .img_tags(img2_tags),
	.img_mfm(img2_mfm), .img_hd(img2_hd),
	.moof_bytes(moof2_bytes), .moof_period(moof2_period),
	.readonly(flp2_readonly), .loading(flp2_loading),
	.hdr_addr(hdr2_addr), .hdr_data(hdr2_data), .is_dc42(flp2_dc42), .file_blks(flp2_blks),
	.dbg(ld2_dbg)
);

se30_flp_encoder #(.BASE(EXT_FLOPPY_BASE)) flp2_encoder
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.disk_in(disk2_in), .img_ds(ds2_eff), .img_tags(img2_tags), .img_800k(img2_800k),
	.img_mfm(img2_mfm), .img_hd(img2_hd),
	.cyl(disk2_cyl), .trk_cyl(trk2_cyl), .trk_valid(trk2_valid),
	.trk_addr(trk2_addr), .trk_side(trk2_side), .trk_bit(trk2_bit),
	.moof_bytes(moof2_bytes), .moof_cells(moof2_cells),
	.arc_done(arc2_done), .moof_cancel(img_mounted[1] || flp2_loading || disk2_wprot),
	.moof_wr_req(moof2_req), .moof_wr_addr(moof2_addr), .moof_wr_data(moof2_data), .moof_wr_ack(de2_ack),
	.moof_commit(moof2_commit), .moof_lba(moof2_lba), .moof_ready(cm2_ready),
	.trk_we(trk2_we), .trk_wbit(trk2_wbit), .hold(enc2_hold), .dec_addr(dec2_addr), .dec_bit(dec2_bit), .enc_idle(enc2_idle),
	.mem_req(en2_req), .mem_addr(en2_addr), .mem_rdata(en2_rdata), .mem_ack(en2_ack),
	.dbg(en2_dbg)
);

se30_flp_decoder #(.BASE(EXT_FLOPPY_BASE)) flp2_decoder
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.disk_in(disk2_in), .loading(flp2_loading), .write_ok(!disk2_wprot),
	.img_ds(img2_ds), .img_800k(img2_800k), .img_tags(img2_tags), .img_mfm(img2_mfm), .img_hd(img2_hd), .ds_eff(ds2_eff),
	.arc_done(arc2_done && moof2_bytes == 0), .arc_side(arc2_side), .arc_start(arc2_start), .arc_end(arc2_end),
	.arc_whole(arc2_whole), .trk_cells(trk2_cells), .cyl(disk2_cyl),
	.dec_addr(dec2_addr), .dec_bit(dec2_bit), .enc_idle(enc2_idle), .hold(enc2_hold),
	.mem_req(sector2_req), .mem_addr(sector2_addr), .mem_wdata(sector2_data), .mem_ack(de2_ack),
	.cm_done(cm2_done), .cm_blk(cm2_blk), .cm_ready(cm2_ready),
	.dbg()
);

assign de2_req = moof2_req || sector2_req;
assign de2_addr = moof2_req ? moof2_addr : sector2_addr;
assign de2_wdata = moof2_req ? moof2_data : sector2_data;

se30_flp_sdwriter #(.BASE(EXT_FLOPPY_BASE)) flp2_sdwriter
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.img_mounted(img_mounted[1]), .loading(flp2_loading), .write_ok(!disk2_wprot),
	.dc42(flp2_dc42), .img_tags(img2_tags), .img_800k(img2_800k), .file_blks(flp2_blks),
	.moof(moof2_bytes != 0),
	.cm_done(moof2_commit || cm2_done), .cm_blk(moof2_commit ? moof2_lba : {1'b0, cm2_blk}), .cm_ready(cm2_ready),
	.flush_req(disk2_eject),
	.hdr_addr(hdr2_addr), .hdr_data(hdr2_data),
	.mem_req(wr2_req), .mem_addr(wr2_addr), .mem_rdata(wr2_rdata), .mem_ack(wr2_ack),
	.sd_lba(flp2_wr_lba), .sd_wr(flp2_sd_wr), .sd_ack(sd_ack[1]),
	.sd_buff_addr(sd_buff_addr[7:0]), .sd_buff_din(flp2_sd_din),
	.busy(), .dbg()
);
end else begin : noext   // no external drive: no image, no disk, no port requests
assign flp2_sd_lba   = 32'd0;
assign sd_rd[1]      = 1'b0;
assign disk2_in      = 1'b0;
assign img2_ds       = 1'b0;
assign img2_800k     = 1'b0;
assign img2_tags     = 1'b0;
assign img2_mfm      = 1'b0;
assign img2_hd       = 1'b0;
assign flp2_readonly = 1'b0;
assign flp2_loading  = 1'b0;
assign ld2_req       = 1'b0;
assign ld2_addr      = 24'd0;
assign ld2_wdata     = 16'd0;
assign ld2_dbg       = 16'd0;
assign en2_req       = 1'b0;
assign en2_addr      = 24'd0;
assign en2_dbg       = 16'd0;
assign trk2_cyl      = 7'd0;
assign trk2_valid    = 1'b0;
assign trk2_bit      = 1'b0;
assign moof2_bytes  = 23'd0;
assign moof2_period = 23'd0;
assign moof2_cells  = 18'd0;
assign flp2_wr_lba   = 32'd0;
assign flp2_sd_wr    = 1'b0;
assign flp2_sd_din   = 16'd0;
assign de2_req       = 1'b0;
assign de2_addr      = 24'd0;
assign de2_wdata     = 16'd0;
assign wr2_req       = 1'b0;
assign wr2_addr      = 24'd0;
end endgenerate

se30_flp_dkmux flp_dkmux
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.ld0_req(ld_req), .ld0_addr(ld_addr), .ld0_wdata(ld_wdata), .ld0_ack(ld_ack),
	.en0_req(en_req), .en0_addr(en_addr), .en0_rdata(en_rdata), .en0_ack(en_ack),
	.ld1_req(ld2_req), .ld1_addr(ld2_addr), .ld1_wdata(ld2_wdata), .ld1_ack(ld2_ack),
	.en1_req(en2_req), .en1_addr(en2_addr), .en1_rdata(en2_rdata), .en1_ack(en2_ack),
	.de0_req(de_req), .de0_addr(de_addr), .de0_wdata(de_wdata), .de0_ack(de_ack),
	.wr0_req(wr_req), .wr0_addr(wr_addr), .wr0_rdata(wr_rdata), .wr0_ack(wr_ack),
	.de1_req(de2_req), .de1_addr(de2_addr), .de1_wdata(de2_wdata), .de1_ack(de2_ack),
	.wr1_req(wr2_req), .wr1_addr(wr2_addr), .wr1_rdata(wr2_rdata), .wr1_ack(wr2_ack),
	.dk_req(dk_req), .dk_we(dk_we), .dk_addr(dk_addr), .dk_wdata(dk_wdata), .dk_rdata(dk_rdata), .dk_ack(dk_ack)
);

///////////////////////   SDRAM   ////////////////////////////////
// rtl/se30_sdram.v (plan 3.3).  Its reset is the PLL's lock alone: the
// ladder is content-preserving and the ROM stays in SDRAM across resets,
// and so does the read-capture training's choice (plan 3.8 item 18):
// cap_sel says which capture it chose, cap_ok which ones passed; both go
// to the probe deck's PSTA.

wire        sdram_ready, cap_sel;
wire  [1:0] cap_ok;
wire [13:0] cap_fail_a, cap_fail_b;
wire        mem_start, mem_req, mem_we, mem_ack;
wire [24:0] mem_addr;
wire  [3:0] mem_be;
wire [31:0] mem_wdata, mem_rdata;

// The JTAG memory peek and poke (plan 3.8 items 18 and 19, the probe deck's
// PPEK/PPOK/PRAW): while pk_hold holds the machine in reset, the poke owns
// the controller's CPU port and its raw experiment port, and on each toggle
// of go reads or writes the longword pk_addr or runs one raw experiment.
// Without the probes the machine owns the ports outright.
wire        pk_hold, pk_start, pk_req, pk_we;
wire [24:0] pk_addr;                    // the 128 MB (plan 13.6: chip 1 above longword $1000000)
wire  [3:0] pk_be;
wire [31:0] pk_wdata;
wire        raw_req, raw_ack;
wire [63:0] raw_ctl;
wire [23:0] raw_addr;
wire        dqm_force;
wire        raw_chip;                   // a raw experiment on chip 1 (plan 13.6)

se30_sdram sdram
(
	.clk(clk_mem), .clk_sdc(clk_sdc), .clk_capa(clk_capa), .clk_capb(clk_capb), .phi(phi), .reset_n(pll_locked),
	.ready(sdram_ready), .cap_sel(cap_sel), .cap_ok(cap_ok), .cap_fail_a(cap_fail_a), .cap_fail_b(cap_fail_b),
	.c1_ok(c1_ok), .c1_fail(),
	.cpu_start(pk_hold ? pk_start : mem_start), .cpu_req(pk_hold ? pk_req : mem_req),
	.cpu_we(pk_hold ? pk_we : mem_we), .cpu_addr(pk_hold ? pk_addr : mem_addr),
	.cpu_be(pk_hold ? pk_be : mem_be), .cpu_wdata(pk_hold ? pk_wdata : mem_wdata),
	.cpu_rdata(mem_rdata), .cpu_ack(mem_ack),
	.dl_req(dl_req), .dl_addr(dl_addr), .dl_data(dl_data), .dl_ack(dl_ack),
	.dk_req(dk_req), .dk_we(dk_we), .dk_addr(dk_addr), .dk_wdata(dk_wdata), .dk_rdata(dk_rdata), .dk_ack(dk_ack),
	.vr_req(vr_req), .vr_we(vr_we), .vr_addr(vr_addr), .vr_be(vr_be), .vr_wdata(vr_wdata), .vr_rdata(vr_rdata), .vr_ack(vr_ack),
	.raw_req(raw_req), .raw_ctl(raw_ctl), .raw_addr(raw_addr), .raw_chip(raw_chip), .raw_ack(raw_ack),
	.dbg_dqm_force(dqm_force), .dbg_wr(dbg_sdw),
	.sd_clk(SDRAM_CLK), .sd_cke(SDRAM_CKE), .sd_addr(SDRAM_A), .sd_ba(SDRAM_BA), .sd_dq(SDRAM_DQ),
	.sd_dqm({SDRAM_DQMH, SDRAM_DQML}), .sd_cs_n(SDRAM_nCS), .sd_ras_n(SDRAM_nRAS),
	.sd_cas_n(SDRAM_nCAS), .sd_we_n(SDRAM_nWE)
);

///////////////////////   THE MACHINE   //////////////////////////

wire        vidout, hsync_n, vsync_n, hblank, vblank;
wire [23:0] rgb;
wire [63:0] dbg_card, dbg_tr_data;
wire  [9:0] dbg_tr_addr, dbg_tr_wptr;
wire [31:0] dbg_addr;
wire  [2:0] dbg_fc;
wire  [1:0] dbg_dsack_n;
wire        dbg_as_n, dbg_rw_n, dbg_berr, dbg_halted, reset_out_n;
wire [31:0] dbg_via;
wire [63:0] dbg_regs;
wire [159:0] dbg_trg;
wire   [1:0] dbg_coff;                  // the cache experiment (dbg_probes' PCOF, SE30_BTRACE builds)
wire [63:0] dbg_swim, dbg_adb;
wire [31:0] dbg_rtc;
wire        dbg_swim_vread;
wire [56:0] dbg_exc;
wire [55:0] dbg_mmuf;
wire [96:0] dbg_rpr;                    // RTRACE's taps (dbg_rtrace.v)
wire [106:0] dbg_rpk;
wire [160:0] dbg_jtp;                   // JTRACE's taps (dbg_jtrace.v)
wire [160:0] dbg_jte;
wire [60:0] dbg_sdw;
wire [63:0] dbg_cache;
wire [15:0] dbg_scsi;
wire [31:0] dbg_scc;
wire [31:0] dbg_asc;
wire  [1:0] dbg_fpu;
wire [35:0] dbg_pace;
// PSCS's sector count: the SCSI slots' sd_ack rising edges (plan 9.8)
reg   [9:0] scsi_sectors = 0;
reg   [1:0] scsi_ack_q = 0;
always @(posedge clk_sys) begin
	scsi_ack_q <= sd_ack[3:2];
	if ((sd_ack[2] && !scsi_ack_q[0]) || (sd_ack[3] && !scsi_ack_q[1])) scsi_sectors <= scsi_sectors + 1'd1;
end

// The OSD's "Mouse speed": the USB mouse's counts divided by 1, 2, 4 or 8
// before the ADB mouse takes them (rtl/se30_adb_dev.v, se30_mouse_speed).
se30_mouse_speed mouse_speed (.clk(clk_sys), .speed(status[7:6]), .ps2_in(ps2_mouse), .ps2_out(ps2_mouse_s));

se30_machine #(.EXT_DRIVE(EXT_DRIVE), .CDROM_EN(CDROM_EN), .KCLK(KCLK), .IICX(IICX)) machine
(
	.clk(clk_sys), .clk_k(clk_k), .phi1(phi1), .phi2(phi2), .reset_n(machine_reset_n), .ram_size(ram_size),
	.mem_start(mem_start), .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
	.mem_be(mem_be), .mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack),
	.declrom_we(declrom_we), .declrom_waddr(declrom_waddr), .declrom_wdata(declrom_wdata),
	.cardrom_we(cardrom_we), .cardrom_waddr(cardrom_waddr), .cardrom_wdata(cardrom_wdata), .clk_pix(clk_pix),
	.poweroff_req(poweroff_req),
	.vr_req(vr_req), .vr_we(vr_we), .vr_addr(vr_addr), .vr_be(vr_be), .vr_wdata(vr_wdata), .vr_rdata(vr_rdata), .vr_ack(vr_ack),
	.vidout(vidout), .rgb(rgb), .dbg_card(dbg_card), .hsync_n(hsync_n), .vsync_n(vsync_n), .hblank(hblank), .vblank(vblank),
	.dbg_tr_addr(dbg_tr_addr), .dbg_tr_data(dbg_tr_data), .dbg_tr_wptr(dbg_tr_wptr),
	.nmi_n(!status[17]), .iix(iix),
	.pace_en(1'b1),
	.dbg_addr(dbg_addr), .dbg_fc(dbg_fc), .dbg_as_n(dbg_as_n), .dbg_rw_n(dbg_rw_n),
	.dbg_dsack_n(dbg_dsack_n), .dbg_berr(dbg_berr), .dbg_halted(dbg_halted), .reset_out_n(reset_out_n),
	.ps2_key(ps2_key), .ps2_mouse(ps2_mouse_s), .timestamp(TIMESTAMP),
	.pram_h_we(pram_h_we), .pram_h_addr(pram_h_addr), .pram_h_wdata(pram_h_wdata), .pram_h_raddr(pram_h_raddr),
	.pram_h_rdata(pram_h_rdata), .pram_wr(pram_wr),
	.adb_pm_we(adb_pm_we), .adb_pm_waddr(adb_pm_waddr), .adb_pm_wdata(adb_pm_wdata),
	.disk_in(disk_in), .disk_eject(disk_eject), .disk_cyl(disk_cyl), .trk_cyl(trk_cyl), .trk_valid(trk_valid),
	.trk_addr(trk_addr), .trk_side(trk_side), .trk_bit(trk_bit),
	.moof_period(moof_period), .moof_cells(moof_cells),
	.disk_wprot(disk_wprot), .disk_hd(img_hd), .trk_we(trk_we), .trk_wbit(trk_wbit), .trk_cells(trk_cells),
	.arc_done(arc_done), .arc_side(arc_side), .arc_start(arc_start), .arc_end(arc_end), .arc_whole(arc_whole),
	.disk2_in(disk2_in), .disk2_eject(disk2_eject), .disk2_cyl(disk2_cyl), .trk2_cyl(trk2_cyl), .trk2_valid(trk2_valid),
	.trk2_addr(trk2_addr), .trk2_side(trk2_side), .trk2_bit(trk2_bit),
	.moof2_period(moof2_period), .moof2_cells(moof2_cells),
	.disk2_wprot(disk2_wprot), .disk2_hd(img2_hd), .trk2_we(trk2_we), .trk2_wbit(trk2_wbit), .trk2_cells(trk2_cells),
	.arc2_done(arc2_done), .arc2_side(arc2_side), .arc2_start(arc2_start), .arc2_end(arc2_end), .arc2_whole(arc2_whole),
	.dbg_via(dbg_via), .dbg_regs(dbg_regs), .dbg_trg(dbg_trg), .dbg_coff(dbg_coff), .dbg_exc(dbg_exc), .dbg_mmuf(dbg_mmuf), .dbg_rpr(dbg_rpr), .dbg_rpk(dbg_rpk), .dbg_jtp(dbg_jtp), .dbg_jte(dbg_jte), .dbg_cache(dbg_cache), .dbg_swim(dbg_swim), .dbg_fdhd2(dbg_fdhd2), .dbg_swim_vread(dbg_swim_vread),
	.dbg_adb(dbg_adb), .dbg_rtc(dbg_rtc), .dbg_scsi(dbg_scsi), .dbg_scc(dbg_scc), .dbg_asc(dbg_asc), .dbg_fpu(dbg_fpu), .dbg_pace(dbg_pace),
	.audio_l(asc_audio_l), .audio_r(asc_audio_r),
	.scsi_img_mounted(img_mounted[4:2]), .scsi_img_blocks(img_size[40:9]),
	.scsi_io_lba(scsi_io_lba), .scsi_io_rd(scsi_io_rd), .scsi_io_wr(scsi_io_wr), .scsi_io_blk_cnt(scsi_io_blk_cnt), .scsi_io_ack(sd_ack[4:2]),
	.scsi_sd_buff_addr(sd_buff_addr), .scsi_sd_buff_dout(sd_buff_dout), .scsi_sd_buff_din(scsi_sd_buff_din),
	.scsi_sd_buff_wr(sd_buff_wr),
	.scc_port_in({midi_rxd, midi_hski, 1'b0, 3'b110}), .scc_port_out(scc_port_out)   // the modem port: MIDI (plan 15.3); the printer port empty
);

assign LED_DISK = {1'b0, dbg_swim[15] | dbg_fdhd2[15]};   // either drive's motor (se30_fdhd's dbg[15])

///////////////////////   MIDI   /////////////////////////////////
// A virtual MIDI interface on the modem port (plan 15; rtl/midi_iface.v):
// the interface's clock on HSKi while the OSD's UART mode is MIDI, TxD to
// the HPS UART (MidiLink, USB MIDI) and the MT32-pi, RxD from both.
wire mt32_use, mt32_midi_rx, mt32_midi_tx;
midi_iface midi_iface
(
	.clk(clk_sys), .rate(status[20:19]), .uart_mode(uart_mode),
	.scc_txd(scc_port_out[5]), .scc_txd_en(scc_port_out[4]), .scc_rxd(midi_rxd), .scc_hski(midi_hski),
	.uart_rxd(UART_RXD), .uart_txd(UART_TXD),
	.mt32_use(mt32_use), .mt32_rxd(mt32_midi_rx), .mt32_txd(mt32_midi_tx)
);

`ifndef SE30_NO_MT32PI
wire [15:0] mt32_i2s_l, mt32_i2s_r;
wire        mt32_available;
wire        mt32_lcd_en, mt32_lcd_pix, mt32_lcd_update;
assign      mt32_use = mt32_available & ~status[21];    // "Use MT32-pi" = Yes
mt32pi mt32pi
(
	.CLK_AUDIO(CLK_AUDIO),
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.VGA_VS(VGA_VS),
	.VGA_DE(~(hblank | vblank)),            // vga_de, below
	.USER_IN(USER_IN),
	.USER_OUT(USER_OUT),
	.reset(~machine_reset_n),
	.midi_tx(mt32_midi_tx),
	.midi_rx(mt32_midi_rx),
	.mt32_i2s_r(mt32_i2s_r),
	.mt32_i2s_l(mt32_i2s_l),
	.mt32_available(mt32_available),
	.mt32_mode_req(status[22]),
	.mt32_rom_req(status[24:23]),
	.mt32_sf_req({5'd0, status[27:25]}),
	.mt32_mode(), .mt32_rom(), .mt32_sf(), .mt32_newmode(),
	.mt32_lcd_en(mt32_lcd_en), .mt32_lcd_pix(mt32_lcd_pix), .mt32_lcd_update(mt32_lcd_update)
);
wire signed [16:0] mt32_l = mt32_use ? {mt32_i2s_l[15], mt32_i2s_l} : 17'sd0;
wire signed [16:0] mt32_r = mt32_use ? {mt32_i2s_r[15], mt32_i2s_r} : 17'sd0;
`else
assign      USER_OUT = '1;
assign      mt32_use = 1'b0;
assign      mt32_midi_rx = 1'b1;
wire signed [16:0] mt32_l = 17'sd0, mt32_r = 17'sd0;
`endif

// the mix: the ASC and the MT32-pi, summed and saturated
wire signed [16:0] mix_l = $signed({asc_audio_l[15], asc_audio_l}) + mt32_l;
wire signed [16:0] mix_r = $signed({asc_audio_r[15], asc_audio_r}) + mt32_r;
assign mix_audio_l = (mix_l[16] != mix_l[15]) ? {mix_l[16], {15{~mix_l[16]}}} : mix_l[15:0];
assign mix_audio_r = (mix_r[16] != mix_r[15]) ? {mix_r[16], {15{~mix_r[16]}}} : mix_r[15:0];

///////////////////////   VIDEO   ////////////////////////////////
// The pixel clock is C16M: one pixel every other clk_sys.  The syncs are
// active low, as MacPlus presents them; the framework normalises.

// The IIcx: the card's own dot clock, a pixel every clock (clk_pix, above).
assign CLK_VIDEO = IICX ? clk_pix : clk_sys;
assign CE_PIXEL  = IICX ? 1'b1 : KCLK ? phi2 : phi1;   // KCLK: the devices' C16M enable is phi2 (se30_machine.v)

// 512 x 342 at square pixels, the SE/30's own image (256:171, as
// MacPlus has it; plan 3.5); the IIcx's card, 640 x 480 (4:3).  The
// framework's video_freak applies the OSD's "Scale" (integer scaling;
// no crop - 342 x 3 and 480 x 2 already fit 1080p); tools/aspect_check.py
// shows every mode fits every panel.
wire [1:0] ar = status[2:1];
wire       vga_de = ~(hblank | vblank);
video_freak video_freak
(
	.*,
	.VGA_DE_IN(vga_de),
	.ARX((!ar) ? (IICX ? 12'd4 : 12'd256) : (ar - 1'd1)),
	.ARY((!ar) ? (IICX ? 12'd3 : 12'd171) : 12'd0),
	.CROP_SIZE(12'd0),
	.CROP_OFF(5'd0),
	.SCALE({1'b0, status[9:8]})
);

assign VGA_HS = hsync_n;
assign VGA_VS = vsync_n;
wire [23:0] rgb_pwr = pwr_off ? 24'd0 : rgb;               // off: the screen dark (the IIcx's soft power)
wire [23:0] rgb_out;
`ifndef SE30_NO_MT32PI
`ifndef SE30_NO_MT32LCD
// the MT32-pi's LCD over the picture (plan 15.6; rtl/mt32_lcd_overlay.v)
mt32_lcd_overlay mt32_lcd_overlay
(
	.clk(CLK_VIDEO), .mode(status[29:28]),
	.lcd_en(mt32_lcd_en), .lcd_pix(mt32_lcd_pix), .lcd_update(mt32_lcd_update),
	.rgb_in(rgb_pwr), .rgb_out(rgb_out)
);
`define SE30_LCD_ON
`endif
`endif
`ifndef SE30_LCD_ON
assign rgb_out = rgb_pwr;
`endif
assign VGA_R  = rgb_out[23:16];
assign VGA_G  = rgb_out[15:8];
assign VGA_B  = rgb_out[7:0];

///////////////////////   PROBES   ///////////////////////////////
// The IIcx card's instrument (plan 14.3 step 6): one JTAG probe, PCRD,
// read with scripts/read_probes.tcl; built with SE30_CARD_PROBE defined in
// MacIIcx.qsf (a debug build, not a release).  Independent of the deck
// below, which the IIcx build has no room for.
`ifdef SE30_CARD_PROBE
reg [63:0] pcrd_r = 0, pcrt_r = 0;
reg [15:0] pcrw_r = 0;
always @(posedge clk_sys) begin pcrd_r <= dbg_card; pcrt_r <= dbg_tr_data; pcrw_r <= {6'd0, dbg_tr_wptr}; end
altsource_probe #(
	.instance_id ("PCRD"), .probe_width (64), .source_width (1),
	.sld_auto_instance_index ("YES")
) cp_pcrd (.probe(pcrd_r), .source(), .source_clk(clk_sys), .source_ena(1'b1));
// the trace: PCRT's source is the entry to read, its probe the entry; PCRW the write pointer
altsource_probe #(
	.instance_id ("PCRT"), .probe_width (64), .source_width (10),
	.sld_auto_instance_index ("YES")
) cp_pcrt (.probe(pcrt_r), .source(dbg_tr_addr), .source_clk(clk_sys), .source_ena(1'b1));
altsource_probe #(
	.instance_id ("PCRW"), .probe_width (16), .source_width (1),
	.sld_auto_instance_index ("YES")
) cp_pcrw (.probe(pcrw_r), .source(), .source_clk(clk_sys), .source_ena(1'b1));
`else
assign dbg_tr_addr = 10'd0;
`endif

// JTAG In-System Probes for the bring-up (plan 3.5), read with
// quartus_stp; FPGA-only, behind USE_DBG_PROBES in MacSE30.qsf.

`ifdef USE_DBG_PROBES
// the data of the machine's last acknowledged memory read, for PMEM (plan
// 3.8 item 18: the reset vector should read $4080002A)
reg [31:0] mem_last_rdata = 0;
always @(posedge clk_sys) if (mem_req && mem_ack && !mem_we) mem_last_rdata <= mem_rdata;

// PFLP (plan 5.12.8): the loader's and the encoder's states, the words the
// disk port has moved, and the bytes the ROM has taken from the SWIM's
// data register (its valid reads)
reg  [15:0] flp_words = 0, flp_bytes = 0, flp2_words = 0;
reg         dk_ack_q = 0, dk2_ack_q = 0;
always @(posedge clk_sys) begin
	dk_ack_q <= dk_ack;
	dk2_ack_q <= ld2_ack | en2_ack;
	if (dk_ack && !dk_ack_q) flp_words <= flp_words + 1'd1;
	if ((ld2_ack | en2_ack) && !dk2_ack_q) flp2_words <= flp2_words + 1'd1;   // PFL2: the external drive's (5.14)
	if (dbg_swim_vread) flp_bytes <= flp_bytes + 1'd1;
end

// PSCT (plan 10.4 item 3): where the SCSI disk's time goes.  Free-running
// counters on clk_sys; the reader takes the difference of two reads, one
// either side of a test (read_probes.tcl scsitime).  An HPS request is
// timed from the target's io_rd or io_wr rising to sd_ack falling (the
// round trip: Linux's response, then the block's transfer while sd_ack is
// high); one request is in flight at a time per disk, and the two disks'
// slots are taken together (the test uses one).  dbg_scsi[1] is a target's
// hold-off (a data phase waiting on the HPS), dbg_scsi[0] GLUE holding the
// CPU at $50006000 for DRQ.  Since multi-block writes (compile 39) a write
// request carries sd_blk_cnt + 1 sectors; st_wr_sec counts them.
// Built with SE30_PERF_PROBES only (above).
`ifdef SE30_PERF_PROBES
reg  [39:0] st_clk = 0, st_bsy = 0, st_hold = 0, st_hsw = 0;
reg  [23:0] st_cmd = 0;
reg  [23:0] st_rd_n = 0, st_rd_max = 0, st_wr_n = 0, st_wr_max = 0;
reg  [39:0] st_rd_sum = 0, st_rd_ack = 0, st_wr_sum = 0, st_wr_ack = 0;
reg  [23:0] st_cur = 0;                     // clocks into the request in flight, saturating
reg  [23:0] st_wr_sec = 0;                  // sectors the write requests carried (sd_blk_cnt + 1 each)
reg   [5:0] st_blk = 0;                     // the request in flight's sd_blk_cnt
reg         st_bsy_q = 0, st_ack_q = 0, st_fly = 0, st_fly_wr = 0;
wire        st_bsy_now = |dbg_scsi[15:14];
wire        st_ack     = |sd_ack[3:2];
always @(posedge clk_sys) begin
	st_clk   <= st_clk + 1'd1;
	st_bsy_q <= st_bsy_now;
	st_ack_q <= st_ack;
	if (st_bsy_now) st_bsy <= st_bsy + 1'd1;
	if (st_bsy_now && !st_bsy_q) st_cmd <= st_cmd + 1'd1;
	if (dbg_scsi[1]) st_hold <= st_hold + 1'd1;
	if (dbg_scsi[0]) st_hsw <= st_hsw + 1'd1;
	if (!st_fly) begin
		if (|scsi_io_rd[1:0] || |scsi_io_wr[1:0]) begin   // the disks (the CD is not measured)
			st_fly <= 1; st_fly_wr <= |scsi_io_wr[1:0]; st_cur <= 24'd1;
			st_blk <= scsi_io_wr[1] ? scsi_io_blk_cnt[11:6] : scsi_io_blk_cnt[5:0];
		end
	end else begin
		if (~&st_cur) st_cur <= st_cur + 1'd1;
		if (st_ack) begin
			if (st_fly_wr) st_wr_ack <= st_wr_ack + 1'd1;
			else           st_rd_ack <= st_rd_ack + 1'd1;
		end
		if (st_ack_q && !st_ack) begin
			st_fly <= 0;
			if (st_fly_wr) begin
				st_wr_n   <= st_wr_n + 1'd1;
				st_wr_sec <= st_wr_sec + st_blk + 1'd1;
				st_wr_sum <= st_wr_sum + st_cur;
				if (st_cur > st_wr_max) st_wr_max <= st_cur;
			end else begin
				st_rd_n   <= st_rd_n + 1'd1;
				st_rd_sum <= st_rd_sum + st_cur;
				if (st_cur > st_rd_max) st_rd_max <= st_cur;
			end
		end
	end
end
wire [463:0] scsi_meter = {st_clk, st_bsy, st_hold, st_hsw, st_cmd,
                           st_rd_n, st_rd_sum, st_rd_ack, st_rd_max,
                           st_wr_n, st_wr_sum, st_wr_ack, st_wr_max, st_wr_sec};
`else
wire [463:0] scsi_meter = 464'd0;
`endif

// The peek and poke.  PPEK's source word is {go, hold, we, raw, 3'b0,
// longword address[24:0]}; PPOK's is {25'b0, raw chip, DQM force, odd,
// byte enables[3:0], write data[31:0]}; PRAW's is the controller's raw
// schedule word (its header).  The address reaches the 128 MB and the raw
// chip bit a 128 MB module's second chip (plan 13.6).
// A toggle of go while hold is up runs one operation: a read or a write
// through the CPU port as GLUE would (start for one clk_sys, then the
// request until the acknowledge), or a raw experiment at word address
// {longword address, odd}.  PPEK's probe returns {operations done[7:0],
// data[31:0]} in ONE word - the count and the data of the same operation,
// so the reader can never pair a new count with old data (item 18's peek
// kept them in two probes and was seen one read behind); PPKS is status.
wire [31:0] pk_src;
wire [63:0] pok_src, praw_src;
reg  [31:0] pk_data = 0;
reg   [7:0] pk_cnt = 0;
reg   [2:0] pk_st = 0;
reg         pk_go_q = 0, pk_start_r = 0, pk_req_r = 0, raw_req_r = 0;
assign pk_hold  = pk_src[30];
assign pk_we    = pk_src[29];
assign pk_addr  = pk_src[24:0];
assign pk_be    = pok_src[35:32];
assign pk_wdata = pok_src[31:0];
assign pk_start = pk_start_r;
assign pk_req   = pk_req_r;
assign raw_req  = raw_req_r;
assign raw_ctl  = praw_src;
assign raw_addr = {pk_src[22:0], pok_src[36]};
assign raw_chip = pok_src[38];
assign dqm_force = pk_hold && pok_src[37];                   // item 21: the mask high (A12:11, item 22)
always @(posedge clk_sys) begin
	pk_go_q    <= pk_src[31];
	pk_start_r <= 0;
	case (pk_st)
		3'd0: if (pk_hold && (pk_src[31] != pk_go_q)) begin
			if (pk_src[28]) begin raw_req_r <= 1; pk_st <= 3; end
			else begin pk_start_r <= 1; pk_st <= 1; end
		end
		3'd1: begin pk_req_r <= 1; pk_st <= 2; end
		3'd2: if (mem_ack) begin
			pk_data <= pk_we ? pk_wdata : mem_rdata; pk_req_r <= 0; pk_cnt <= pk_cnt + 1'd1; pk_st <= 0;
		end
		3'd3: if (raw_ack) begin raw_req_r <= 0; pk_data <= mem_rdata; pk_cnt <= pk_cnt + 1'd1; pk_st <= 4; end  // a raw READ's words
		3'd4: if (!raw_ack) pk_st <= 0;                              // the level clears before the next operation
		default: pk_st <= 0;
	endcase
	if (!pk_hold) begin pk_req_r <= 0; raw_req_r <= 0; pk_st <= 0; end
end

dbg_probes #(.PERF_PROBES(PERF_PROBES), .PBER(PBER), .BTRACE(BTRACE), .RTRACE(RTRACE), .JTRACE(JTRACE), .LEAN(LEAN), .LEAN_CPU(LEAN_CPU)) probes
(
	.clk(clk_sys), .phi1(phi1), .reset_n(machine_reset_n),
	.cpu_addr(dbg_addr), .cpu_fc(dbg_fc), .cpu_as_n(dbg_as_n), .cpu_rw_n(dbg_rw_n),
	.dsack_n(dbg_dsack_n), .berr(dbg_berr), .halted(dbg_halted), .sdram_ready(sdram_ready),
	.sdram_cap({cap_sel, ~|cap_ok, cap_ok}),
	.cap_detail({cap_sel, ~|cap_ok, cap_ok, cap_fail_a, cap_fail_b}),
	.mem_last(mem_last_rdata),
	.peek_src(pk_src), .peek_data({pk_cnt, pk_data}),
	.peek_stat({pk_cnt, 2'b0, raw_ack, pk_hold, pk_req_r, pk_st}),
	.poke_src(pok_src), .raw_src(praw_src),
	.rom_loaded(rom_loaded), .via_state(dbg_via), .cpu_regs(dbg_regs), .swim_state(dbg_swim),
	.adb_state(dbg_adb), .rtc_state(dbg_rtc),
	.flp_state({ld_dbg, en_dbg, flp_words, flp_bytes}),
	.flp2_state({ld2_dbg, en2_dbg, dbg_fdhd2, flp2_words}),
	.fwr_state({de_dbg, wr_dbg}),
	.exc_state(dbg_exc), .berr_state(dbg_mmuf),
	.trg_regs(dbg_trg), .trg_hold(trg_hold), .coff(dbg_coff),
	.cache_state(dbg_cache),
	.scsi_state({dbg_scsi, scsi_io_rd[1:0], scsi_io_wr[1:0], sd_ack[3:2], scsi_sectors}),
	.scsi_meter(scsi_meter),
	.scc_state(dbg_scc),
	.asc_state(dbg_asc),
	.fpu_state(dbg_fpu),
	.pace_ev(dbg_pace),
	.rpl_frame(dbg_rpr), .rpl_kwrite(dbg_rpk), .rpl_sdram(dbg_sdw),
	.jt_tap(dbg_jtp), .jt_etap(dbg_jte)
);
`else
assign pk_hold = 1'b0;
assign trg_hold = 1'b0;
assign dbg_coff = 2'b00;
assign pk_start = 1'b0;
assign pk_req = 1'b0;
assign pk_we = 1'b0;
assign pk_addr = 25'd0;
assign pk_be = 4'd0;
assign pk_wdata = 32'd0;
assign raw_req = 1'b0;
assign raw_ctl = 64'd0;
assign raw_addr = 24'd0;
assign raw_chip = 1'b0;
assign dqm_force = 1'b0;
`endif

endmodule
