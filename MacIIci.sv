//============================================================================
//  Macintosh IIci for MiSTer
//
//  The framework shell around rtl/iici_machine.v: the PLL, hps_io, the
//  reset, the ROM downloads, the floppy's image chain, the PRAM image, the
//  SDRAM controller and the video, upright or rotated.
//
//  MACIISI (MacIIsi.qsf): the Macintosh IIsi, the same board at 20 MHz with
//  Egret, 1 MB on the board and no cache card.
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

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;

assign VGA_SL = 0;
assign VGA_F1 = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

wire [15:0] asc_audio_l, asc_audio_r;
assign AUDIO_S = 1;
assign AUDIO_L = asc_audio_l;
assign AUDIO_R = asc_audio_r;
assign AUDIO_MIX = 0;

assign LED_POWER = 0;
assign LED_USER  = ioctl_download;
assign LED_DISK  = 0;
assign BUTTONS   = 0;

`include "build_id.v"

// Memory: 4 MB (bank A), 8 MB (4 + 4), 16 MB (bank A), 32 MB (16 + 16); bank B needs a 64 MB SDRAM
// module or more.  The monitor is latched at reset (the ROM reads its sense lines once); the rotation
// takes effect at once.  Speed Fast: every speed restraint off - the CPU unpaced, the MDU's fast memory,
// the 68882 without its clock padding, the SWIM's polls; latched at reset, like the monitor.
localparam IIXX = 0;
`ifdef MACIISI
localparam IISI = 1;
`else
localparam IISI = 0;
`endif
localparam CONF_STR = {
`ifdef MACIISI
	"MACIISI;;",
`else
	"MACIICI;;",
`endif
	// the media, the machine, then the Audio & Video and Advanced pages (the layout of Meauxdal's LC 475 core);
	// "Changes pending" while a setting taken at reset (Speed, Memory, Cache card, Monitor, Wipe PRAM) differs
	"-;",
	"SC2,IMGVHDHDA,Mount SCSI-0;",
	"SC3,IMGVHDHDA,Mount SCSI-1;",
	"SC4,ISOTO*,Mount CD-ROM;",
	"-;",
	"S0,DSKIM*DC*MO*,Mount Internal Floppy;",
	"-;",
	"O[20],Speed,Standard,Fast;",
`ifdef MACIISI
	"h0O[21],Memory,2 MB,5 MB;",
	"h1O[22:21],Memory,2 MB,5 MB,17 MB;",
	"O[23],FPU,68882,None;",
`else
	"h0O[21],Memory,4 MB,16 MB;",
	"h1O[22:21],Memory,4 MB,8 MB,16 MB,32 MB;",
	"O[14:13],Cache card,None,32 KB,128 KB;",
`endif
	"-;",
	"P1,Audio & Video;",
	"P1-;",
	"P1O[19:18],Monitor,640x480 RGB,Portrait 640x870,512x384 RGB;",
	"D2P1O[16:15],Portrait rotated,No,Clockwise,Anticlockwise;",
	"P1O[2:1],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"P1O[9:8],Scale,Normal,V-Integer,Narrower HV-Integer,Wider HV-Integer;",
	"P2,Advanced;",
	"P2-;",
	"P2SC5,NVR,Mount PRAM;",
	"P2T[3],Wipe PRAM (erases settings!);",
	"P2-;",
	"P2O[7:6],Mouse speed,Normal,/2,/4,/8;",
	"P2O[5],Power switch,Normal,Locked on;",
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
wire  [24:0] ps2_mouse_s;
wire  [32:0] TIMESTAMP;
wire         ioctl_download, ioctl_wr;
wire  [15:0] ioctl_index;
wire  [26:0] ioctl_addr;
wire  [15:0] ioctl_dout;
wire         ioctl_wait;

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
wire  [31:0] flp_sd_lba, flp_wr_lba;
wire         flp_sd_wr;
wire  [15:0] flp_sd_din;
wire  [95:0] scsi_io_lba;
wire  [47:0] scsi_sd_buff_din;
wire   [2:0] scsi_io_rd, scsi_io_wr;
wire  [17:0] scsi_io_blk_cnt;
assign sd_lba[0]      = flp_sd_wr ? flp_wr_lba : flp_sd_lba;
assign sd_lba[1]      = 32'd0;
assign sd_lba[2]      = scsi_io_lba[31:0];
assign sd_lba[3]      = scsi_io_lba[63:32];
assign sd_lba[4]      = scsi_io_lba[95:64];
assign sd_lba[5]      = 32'd0;
assign sd_blk_cnt[0]  = 6'd0;
assign sd_blk_cnt[1]  = 6'd0;
assign sd_blk_cnt[2]  = scsi_io_blk_cnt[5:0];
assign sd_blk_cnt[3]  = scsi_io_blk_cnt[11:6];
assign sd_blk_cnt[4]  = 6'd0;
assign sd_blk_cnt[5]  = 6'd0;
assign sd_buff_din[0] = flp_sd_din;
assign sd_buff_din[1] = 16'd0;
assign sd_buff_din[2] = scsi_sd_buff_din[15:0];
assign sd_buff_din[3] = scsi_sd_buff_din[31:16];
assign sd_buff_din[4] = scsi_sd_buff_din[47:32];
assign sd_buff_din[5] = pram_sd_din;
assign sd_rd[1]       = 1'b0;
assign sd_rd[4:2]     = scsi_io_rd;
assign sd_rd[5]       = pram_sd_rd;
assign sd_wr          = {pram_sd_wr, 1'b0, scsi_io_wr[1:0], 1'b0, flp_sd_wr};

wire [15:0] sdram_sz;
wire [15:0] menumask;

wire        rotated;                         // the Portrait Display turned (below)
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
	// the Portrait Display turned: Main_MiSTer swaps width and height in its scaling
	.video_rotated(rotated)
);

///////////////////////   CLOCKS   ///////////////////////////////
// clk_sys 50 MHz; clk_mem 100 MHz and its three shifted copies for the SDRAM; clk_k 25 MHz, the
// CPU clock; clk_vid, the RBV's video.  phi2: the clk_sys clock after a clk_k rising edge.
// The IIsi: 40, 80 and 20 MHz.

wire clk_sys, clk_mem, clk_sdc, clk_capa, clk_capb, clk_k, clk_vid, pll_locked;
pll_iici pll
(
	.refclk(CLK_50M),
	.rst(0),
	.outclk_0(clk_sys),
	.outclk_1(clk_mem),
	.outclk_2(clk_sdc),
	.outclk_3(clk_capa),
	.outclk_4(clk_capb),
	.outclk_5(clk_k),
	.outclk_6(clk_vid),
	.locked(pll_locked)
);

reg tk = 0, tk_q = 0;
always @(posedge clk_k) tk <= ~tk;
always @(posedge clk_sys) tk_q <= tk;
wire phi  = tk ^ tk_q;
wire phi1 = ~phi;
wire phi2 = phi;

reg [1:0] lock_s = 0;
always @(posedge clk_sys) lock_s <= {lock_s[0], pll_locked};

///////////////////////   RESET   ////////////////////////////////
// held until boot0.rom is in, while any download runs, until the SDRAM is trained, on any reset,
// until the saved PRAM is in, and while the soft power is off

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

wire sdram_ready, pram_ready, pram_restart;
reg [15:0] rst_cnt = '1;
always @(posedge clk_sys) begin
	if (!lock_s[1] || !rom_loaded || !sdram_ready || status[0] || buttons[1] || RESET || ioctl_download ||
	    !pram_ready || pram_restart || pwr_off || pwr_restart) begin
		rst_cnt <= '1;
		machine_reset_n <= 0;
	end else if (rst_cnt != 0) rst_cnt <= rst_cnt - 1'd1;
	else machine_reset_n <= 1;
end

// the SIMMs and the monitor change only while the machine is held
wire        big = sdram_sz[15] && (sdram_sz[1:0] >= 2'd2);   // a 64 or 128 MB module: bank B fits
// Monitor: bits 19:18, 0 = 640 x 480, 1 = Portrait, 2 = the 12-inch RGB (512 x 384), 3 = 640 x 480 (it was bit 12).
// Speed: bit 20, 0 = Standard, 1 = Fast.
wire  [1:0] mon_osd = (status[19:18] == 2'd3) ? 2'd0 : status[19:18];
// bit 2: no Portrait chosen - rotation greyed out; bit 3: a setting taken at reset differs from the running
// machine's - the OSD's "Changes pending"
wire        settings_pending;
assign      menumask = {12'd0, settings_pending, mon_osd != 2'd1, big, !big};
wire        iixx_osd = IIXX || status[20];
wire  [1:0] cache_osd = (IISI || status[14:13] == 2'd3) ? 2'd0 : status[14:13];
// Memory: bits 22:21, 4 / 8 / 16 / 32 MB (a 32 MB module: bit 21, 4 / 16 MB); bits 11:10 retired, so an old
// saved choice is not read as another size.  mem_osd is the code the banks are set from.
`ifdef MACIISI
// The IIsi: 2 / 5 / 17 MB (no 1 MB: never sold, and System 6.0.8 does not start in it); a 32 MB module:
// 2 / 5 MB.  1 MB on the board, the SIMMs in bank B.
wire  [1:0] mem_osd = !big ? {1'b0, status[21]} : (status[22:21] == 2'd3) ? 2'd0 : status[22:21];
`else
wire  [1:0] mem_osd = !big ? (status[21] ? 2'd0 : 2'd1) :
                      (status[22:21] == 2'd0) ? 2'd1 : (status[22:21] == 2'd1) ? 2'd2 :
                      (status[22:21] == 2'd2) ? 2'd0 : 2'd3;
`endif
reg   [1:0] mem_cfg = 2'd0;                 // the memory choice the banks were set from
reg   [1:0] bank_a = 2'd3, bank_b = 2'd0;
reg         portrait = 0;
reg         rgb12 = 0;
reg         iixx_on = IIXX;                 // Speed Fast: static, false-pathed (MacIIci.sdc)
reg   [1:0] cache_card = 0;                 // the RAM cache card: 0 none, 1 = 32 KB, 2 = 128 KB (fitted with the power off)
// The IIsi's FPU (Daniel 2026-12-27): bit 23, 0 = a 68882 (as on Apple's NuBus or 030 Direct Slot adapter
// card), 1 = none, as the IIsi's own board.  The IIci always has its 68882.
wire        fpu_osd = !(IISI && status[23]);
reg         fpu_on = 1;
always @(posedge clk_sys) if (!machine_reset_n) begin
	portrait <= (mon_osd == 2'd1);
	rgb12 <= (mon_osd == 2'd2);
	iixx_on <= iixx_osd;
	cache_card <= cache_osd;
	fpu_on <= fpu_osd;
	mem_cfg <= mem_osd;
`ifdef MACIISI
	bank_a <= 2'd1;                         // 1 MB on the board
	case (mem_osd)
		2'd0:    bank_b <= 2'd1;            // + 1 MB = 2 MB
		2'd1:    bank_b <= 2'd2;            // + 4 MB = 5 MB
		default: bank_b <= 2'd3;            // + 16 MB = 17 MB
	endcase
`else
	case (mem_osd)
		2'd0: begin bank_a <= 2'd3; bank_b <= 2'd0; end
		2'd1: begin bank_a <= 2'd2; bank_b <= 2'd0; end
		2'd2: begin bank_a <= 2'd2; bank_b <= 2'd2; end
		2'd3: begin bank_a <= 2'd3; bank_b <= 2'd3; end
	endcase
`endif
end
// Wipe PRAM (as Meauxdal's cores): the item arms the wipe ("Changes pending"); Apply and reset carries it out
reg         wipe_armed = 0, wipe_q = 0, apply_q = 0, pram_wipe = 0;
always @(posedge clk_sys) begin
	wipe_q <= status[3]; apply_q <= status[0]; pram_wipe <= 0;
	if (status[3] && !wipe_q) wipe_armed <= 1;
	if (status[0] && !apply_q && wipe_armed) begin wipe_armed <= 0; pram_wipe <= 1; end
end
assign settings_pending = (portrait != (mon_osd == 2'd1)) || (rgb12 != (mon_osd == 2'd2)) || (iixx_on != iixx_osd) ||
                          (cache_card != cache_osd) || (fpu_on != fpu_osd) || (mem_cfg != mem_osd) || wipe_armed;

///////////////////////   PERSISTENT PRAM   //////////////////////
wire        pram_sd_rd, pram_sd_wr;
wire [15:0] pram_sd_din;
wire        pram_h_we, pram_wr;
wire  [7:0] pram_h_addr, pram_h_wdata, pram_h_raddr, pram_h_rdata;
se30_pram pram (
	.clk(clk_sys), .reset(!lock_s[1]),
	.osd_open(OSD_STATUS), .wipe(pram_wipe),
	.img_mounted(img_mounted[5]), .img_present(img_size != 64'd0),
	.sd_rd(pram_sd_rd), .sd_wr(pram_sd_wr), .sd_ack(sd_ack[5]), .sd_buff_addr(sd_buff_addr[7:0]),
	.sd_buff_dout(sd_buff_dout), .sd_buff_wr(sd_buff_wr), .sd_buff_din(pram_sd_din),
	.h_we(pram_h_we), .h_addr(pram_h_addr), .h_wdata(pram_h_wdata), .h_raddr(pram_h_raddr),
	.h_rdata(pram_h_rdata), .pram_wr(pram_wr),
	.ready(pram_ready), .restart(pram_restart), .dbg());

///////////////////////   ROM DOWNLOADS   ////////////////////////
// boot0.rom, the 512 KB IIci ROM, to the SDRAM's ROM region (word $C00000); boot2.rom, the ADB
// transceiver's program, into its store
// The IIsi: boot0.rom is its own 512 KB ROM, boot2.rom Egret's 4352-byte firmware.

wire boot0 = (ioctl_index[7:0] == 8'h00);
wire boot2 = (ioctl_index[7:0] == 8'h80);

reg         adb_pm_we = 0;
reg   [8:0] adb_pm_waddr;
reg  [11:0] adb_pm_wdata;
always @(posedge clk_sys) begin
	adb_pm_we <= ioctl_wr && ioctl_download && boot2 && ioctl_addr[26:10] == 0;
	adb_pm_waddr <= ioctl_addr[9:1];
	adb_pm_wdata <= ioctl_dout[11:0];
end

reg         egret_we = 0;
reg  [11:0] egret_waddr;
reg  [15:0] egret_wdata;
always @(posedge clk_sys) begin
	egret_we <= ioctl_wr && ioctl_download && boot2 && ioctl_addr[26:13] == 0;
	egret_waddr <= ioctl_addr[12:1];
	egret_wdata <= ioctl_dout;
end

reg         dl_req = 0;
reg  [23:0] dl_addr;
reg  [15:0] dl_data;
wire        dl_ack;
assign ioctl_wait = dl_req;
always @(posedge clk_sys) begin
	if (ioctl_wr && ioctl_download && boot0) begin
		dl_req  <= 1;
		dl_addr <= 24'hC00000 + ioctl_addr[18:1];
		dl_data <= {ioctl_dout[7:0], ioctl_dout[15:8]};
	end else if (dl_req && dl_ack) dl_req <= 0;
end

///////////////////////   THE FLOPPY   ///////////////////////////
// the internal drive: the image at word $800000, the encoder, the decoder and the SD writer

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
wire [15:0] dk_wdata, dk_rdata;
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
	.dbg()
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
	.dbg()
);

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
	.dbg()
);

// a MOOF track's changed blocks and the decoder's sectors share the disk port's write side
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
	.busy(), .dbg()
);

se30_flp_dkmux flp_dkmux
(
	.clk(clk_sys), .reset_n(flp_reset_n),
	.ld0_req(ld_req), .ld0_addr(ld_addr), .ld0_wdata(ld_wdata), .ld0_ack(ld_ack),
	.en0_req(en_req), .en0_addr(en_addr), .en0_rdata(en_rdata), .en0_ack(en_ack),
	.ld1_req(1'b0), .ld1_addr(24'd0), .ld1_wdata(16'd0), .ld1_ack(),
	.en1_req(1'b0), .en1_addr(24'd0), .en1_rdata(), .en1_ack(),
	.de0_req(de_req), .de0_addr(de_addr), .de0_wdata(de_wdata), .de0_ack(de_ack),
	.wr0_req(wr_req), .wr0_addr(wr_addr), .wr0_rdata(wr_rdata), .wr0_ack(wr_ack),
	.de1_req(1'b0), .de1_addr(24'd0), .de1_wdata(16'd0), .de1_ack(),
	.wr1_req(1'b0), .wr1_addr(24'd0), .wr1_rdata(), .wr1_ack(),
	.dk_req(dk_req), .dk_we(dk_we), .dk_addr(dk_addr), .dk_wdata(dk_wdata), .dk_rdata(dk_rdata), .dk_ack(dk_ack)
);

///////////////////////   SDRAM   ////////////////////////////////
// reset by the PLL's lock alone: the ROM and the training's choice stay across the machine's resets

wire        cap_sel;
wire  [1:0] cap_ok;
wire [13:0] cap_fail_a, cap_fail_b;
wire        mem_req, mem_we, mem_burst, mem_ack, mem_soon, mem_refresh, v_req, v_ack;
wire [24:0] mem_addr, v_addr;
wire  [3:0] mem_be;
wire [31:0] mem_wdata, mem_rdata, v_rdata;

iici_sdram #(.CLK_MHZ(IISI ? 80 : 100)) sdram
(
	.clk(clk_mem), .clk_sdc(clk_sdc), .clk_capa(clk_capa), .clk_capb(clk_capb), .phi(phi), .reset_n(pll_locked),
	.ready(sdram_ready), .cap_sel(cap_sel), .cap_ok(cap_ok), .cap_fail_a(cap_fail_a), .cap_fail_b(cap_fail_b),
	.c1_ok(), .c1_fail(), .dbg_state(d_sdr),
	.m_req(mem_req), .m_we(mem_we), .m_burst(mem_burst), .m_addr(mem_addr), .m_be(mem_be), .m_wdata(mem_wdata),
	.m_rdata(mem_rdata), .m_ack(mem_ack), .m_soon(mem_soon), .m_refresh(mem_refresh),
	.v_req(v_req), .v_addr(v_addr), .v_rdata(v_rdata), .v_ack(v_ack),
	.dl_req(dl_req), .dl_addr(dl_addr), .dl_data(dl_data), .dl_ack(dl_ack),
	.dk_req(dk_req), .dk_we(dk_we), .dk_addr(dk_addr), .dk_wdata(dk_wdata), .dk_rdata(dk_rdata), .dk_ack(dk_ack),
	.sd_clk(SDRAM_CLK), .sd_cke(SDRAM_CKE), .sd_addr(SDRAM_A), .sd_ba(SDRAM_BA), .sd_dq(SDRAM_DQ),
	.sd_dqm({SDRAM_DQMH, SDRAM_DQML}), .sd_cs_n(SDRAM_nCS), .sd_ras_n(SDRAM_nRAS),
	.sd_cas_n(SDRAM_nCAS), .sd_we_n(SDRAM_nWE)
);

///////////////////////   THE MACHINE   //////////////////////////

wire        ce_pix, hsync_n, vsync_n, hblank, vblank;
wire  [7:0] vid_r, vid_g, vid_b;

se30_mouse_speed mouse_speed (.clk(clk_sys), .speed(status[7:6]), .ps2_in(ps2_mouse), .ps2_out(ps2_mouse_s));

iici_machine #(.IISI(IISI)) machine
(
	.clk(clk_sys), .clk_k(clk_k), .clk_vid(clk_vid), .portrait(portrait), .rgb12(rgb12), .phi1(phi1), .phi2(phi2),
	.reset_n(machine_reset_n), .bank_a(bank_a), .bank_b(bank_b), .cache_card(cache_card),
	.mem_req(mem_req), .mem_we(mem_we), .mem_burst(mem_burst), .mem_addr(mem_addr), .mem_be(mem_be),
	.mem_wdata(mem_wdata), .mem_rdata(mem_rdata), .mem_ack(mem_ack), .mem_soon(mem_soon), .mem_refresh(mem_refresh),
	.v_req(v_req), .v_addr(v_addr), .v_rdata(v_rdata), .v_ack(v_ack),
	.ce_pix(ce_pix), .vid_r(vid_r), .vid_g(vid_g), .vid_b(vid_b),
	.hsync_n(hsync_n), .vsync_n(vsync_n), .hblank(hblank), .vblank(vblank), .poweroff_req(poweroff_req), .power_off(pwr_off),
	.nmi_n(!status[17]), .pace_en(!iixx_on), .fpu_en(fpu_on), .iixx(iixx_on),
	.ps2_key(ps2_key), .ps2_mouse(ps2_mouse_s), .timestamp(TIMESTAMP),
	.pram_h_we(pram_h_we), .pram_h_addr(pram_h_addr), .pram_h_wdata(pram_h_wdata), .pram_h_raddr(pram_h_raddr),
	.pram_h_rdata(pram_h_rdata), .pram_wr(pram_wr),
	.adb_pm_we(adb_pm_we), .adb_pm_waddr(adb_pm_waddr), .adb_pm_wdata(adb_pm_wdata),
	.egret_we(egret_we), .egret_waddr(egret_waddr), .egret_wdata(egret_wdata),
	.disk_in(disk_in), .disk_eject(disk_eject), .disk_cyl(disk_cyl), .trk_cyl(trk_cyl), .trk_valid(trk_valid),
	.trk_addr(trk_addr), .trk_side(trk_side), .trk_bit(trk_bit),
	.moof_period(moof_period), .moof_cells(moof_cells),
	.disk_wprot(disk_wprot), .disk_hd(img_hd), .trk_we(trk_we), .trk_wbit(trk_wbit), .trk_cells(trk_cells),
	.arc_done(arc_done), .arc_side(arc_side), .arc_start(arc_start), .arc_end(arc_end), .arc_whole(arc_whole),
	.scsi_img_mounted(img_mounted[4:2]), .scsi_img_blocks(img_size[40:9]),
	.scsi_io_lba(scsi_io_lba), .scsi_io_rd(scsi_io_rd), .scsi_io_wr(scsi_io_wr), .scsi_io_blk_cnt(scsi_io_blk_cnt), .scsi_io_ack(sd_ack[4:2]),
	.scsi_sd_buff_addr(sd_buff_addr), .scsi_sd_buff_dout(sd_buff_dout), .scsi_sd_buff_din(scsi_sd_buff_din),
	.scsi_sd_buff_wr(sd_buff_wr),
	.scc_port_in(6'b110_110), .scc_port_out(),
	.audio_l(asc_audio_l), .audio_r(asc_audio_r),
	.dbg_addr(d_addr), .dbg_fc(d_fc), .dbg_as_n(d_as_n), .dbg_rw_n(d_rw_n), .dbg_dsack_n(d_dsack_n), .dbg_berr(d_berr),
	.dbg_halted(d_halted), .reset_out_n(),
	.dbg_regs(d_regs), .dbg_overlay(d_overlay), .dbg_late(d_late), .dbg_int(d_int), .dbg_cfg(d_cfg),
	.dbg_din(d_din), .dbg_dout(d_dout), .dbg_siz(d_siz), .dbg_jtp(), .dbg_mem(d_mem), .dbg_fifo(d_fifo), .dbg_xc(d_xc), .dbg_exc(d_exc), .dbg_wrap(d_wrap)
);

// debug outputs of the machine, unused
wire [31:0] d_addr;
wire  [2:0] d_fc;
wire  [1:0] d_dsack_n;
wire        d_as_n, d_rw_n, d_berr, d_halted, d_overlay;
wire [63:0] d_regs, d_int;
wire [15:0] d_late;
wire  [3:0] d_cfg;
wire [31:0] d_din, d_dout;
wire  [1:0] d_siz;
wire [31:0] d_mem, d_sdr;
wire [31:0] d_fifo;
wire [47:0] d_xc;
wire [56:0] d_exc;
wire [47:0] d_wrap;
assign d_cfg = 4'd0;

///////////////////////   VIDEO   ////////////////////////////////
// The RBV's picture on clk_vid.  Aspect: the 640 x 480 monitor and the
// 12-inch RGB (512 x 384) 4:3; the Portrait Display square pixels, 640:870.

assign CLK_VIDEO = clk_vid;
assign CE_PIXEL  = ce_pix;

wire [1:0] ar = status[2:1];
wire       vga_de = ~(hblank | vblank);
// rotated, the scaler shows the frame buffer (870 x 640); video_freak's
// integer scales measure the picture coming in, so they are off then
assign     rotated = portrait && (status[16:15] == 2'd1 || status[16:15] == 2'd2);
video_freak video_freak
(
	.*,
	.VGA_DE_IN(vga_de),
	.ARX((!ar) ? (rotated ? 12'd870 : portrait ? 12'd640 : 12'd4) : (ar - 1'd1)),
	.ARY((!ar) ? (rotated ? 12'd640 : portrait ? 12'd870 : 12'd3) : 12'd0),
	.CROP_SIZE(12'd0),
	.CROP_OFF(5'd0),
	.SCALE(rotated ? 3'd0 : {1'b0, status[9:8]})
);

assign VGA_HS = hsync_n;
assign VGA_VS = vsync_n;
// the Portrait Display is monochrome: its one video line is the blue channel
// (the driver loads its greys there alone)
assign VGA_R  = pwr_off ? 8'd0 : portrait ? vid_b : vid_r;
assign VGA_G  = pwr_off ? 8'd0 : portrait ? vid_b : vid_g;
assign VGA_B  = pwr_off ? 8'd0 : vid_b;

// the Portrait Display turned a quarter turn through a frame buffer in DDR (the analogue output
// stays upright)
assign FB_FORCE_BLANK = 0;
iici_rotate rotate (
	.clk(clk_vid), .ce(ce_pix), .de(vga_de), .vblank(vblank), .grey(VGA_B),
	.enable_in(rotated), .cw_in(status[16:15] == 2'd1),
	.FB_EN(FB_EN), .FB_FORMAT(FB_FORMAT), .FB_WIDTH(FB_WIDTH), .FB_HEIGHT(FB_HEIGHT),
	.FB_BASE(FB_BASE), .FB_STRIDE(FB_STRIDE), .FB_VBL(FB_VBL), .FB_LL(FB_LL),
	.FB_PAL_CLK(FB_PAL_CLK), .FB_PAL_ADDR(FB_PAL_ADDR), .FB_PAL_DOUT(FB_PAL_DOUT), .FB_PAL_WR(FB_PAL_WR),
	.DDRAM_CLK(DDRAM_CLK), .DDRAM_BUSY(DDRAM_BUSY), .DDRAM_BURSTCNT(DDRAM_BURSTCNT), .DDRAM_ADDR(DDRAM_ADDR),
	.DDRAM_DIN(DDRAM_DIN), .DDRAM_BE(DDRAM_BE), .DDRAM_WE(DDRAM_WE), .DDRAM_RD(DDRAM_RD),
	.overrun()
);

endmodule
