// se30_machine.v - the SE/30's logic board: the 68030 and 68882, GLUE, the video, the two VIAs,
// the SWIM and its drive, the ADB, the clock chip, the ASC, SCSI and the SCC, on one memory port.

`timescale 1ns/1ps

module se30_machine #(
  parameter DECLROM_HEX = "",          // the video's declaration ROM preload, for simulation
  parameter V_TOTAL     = 370,
  parameter FPU_UCODE   = "rtl/fpu/ucode/",  // the 68882's microcode images
  parameter EXT_DRIVE   = 1,                 // the external FDHD on /ENBL2
  parameter CDROM_EN    = 1,                 // the CD-ROM at SCSI ID 3
  parameter KCLK        = 0,                 // 1: the CPU kernel on clk_k (tg68k.v CLOCKING)
  parameter ROM_AW      = 16,                // the ROM's longword address bits (16 = 256 KB; 17 = 512 KB)
  parameter IICX        = 0                  // the Macintosh IIcx: the video card in NuBus slot $9, its identity lines
) (
  input         clk,
  input         clk_k,                 // KCLK: the CPU clock, clk / 2, rising at the end of each phi1 clk
  input         phi1,
  input         phi2,
  input         reset_n,
  input   [1:0] ram_size,              // the SIMMs: 0 = 8, 1 = 16, 2 = 32, 3 = 64 MB (se30_simms; the top latches it at reset)

  // the memory port, to se30_sdram
  output        mem_start,
  output        mem_req,
  output        mem_we,
  output [24:0] mem_addr,
  output  [3:0] mem_be,
  output [31:0] mem_wdata,
  input  [31:0] mem_rdata,
  input         mem_ack,

  // the declaration ROM's load (boot1.rom)
  input         declrom_we,
  input  [12:0] declrom_waddr,
  input   [7:0] declrom_wdata,

  // the IIcx card: its declaration ROM's load (boot3.rom) and its dot clock
  input         cardrom_we,
  input  [11:0] cardrom_waddr,
  input   [7:0] cardrom_wdata,
  input         clk_pix,
  // and its VRAM above its block RAM, in SDRAM at word $A00000
  output        vr_req,
  output        vr_we,
  output [22:0] vr_addr,
  output  [3:0] vr_be,
  output [31:0] vr_wdata,
  input  [31:0] vr_rdata,
  input         vr_ack,

  // the IIcx's soft power: VIA2 PB2, /POWEROFF, driven low
  output        poweroff_req,

  // video, 1 = black; the IIcx's colour, on clk_pix, in rgb
  output        vidout,
  output [23:0] rgb,
  output [63:0] dbg_card,                       // debug: the IIcx card's last register write
  input   [9:0] dbg_tr_addr,                    // debug: the IIcx trace's entry to read ...
  output [63:0] dbg_tr_data,                    // ... the entry, a clock later
  output  [9:0] dbg_tr_wptr,                    // ... the next entry written
  output        hsync_n,
  output        vsync_n,
  output        hblank,
  output        vblank,

  // the programmer's switch
  input         nmi_n,                 // the interrupt button, low while pressed
  input         iix,                   // the IIcx as a IIx (the Model option): PA6 and PB3 low; latched at reset
  input         pace_en,               // the kernel held to the 68030's instruction times

  // the keyboard, the mouse and the time, from hps_io
  input  [10:0] ps2_key,
  input  [24:0] ps2_mouse,
  input  [32:0] timestamp,
  // the RTC's host port, for persistent PRAM
  input         pram_h_we,
  input   [7:0] pram_h_addr,
  input   [7:0] pram_h_wdata,
  input   [7:0] pram_h_raddr,
  output  [7:0] pram_h_rdata,
  output        pram_wr,             // the Mac wrote PRAM

  // the ADB transceiver's program (boot2.rom)
  input         adb_pm_we,
  input   [8:0] adb_pm_waddr,
  input  [11:0] adb_pm_wdata,

  // the internal drive's disk interface
  input         disk_in,               // the loader: a whole image is in SDRAM
  output        disk_eject,            // the drive's eject command: one clock
  output  [6:0] disk_cyl,              // the head's cylinder
  input   [6:0] trk_cyl,               // the encoder: the cylinder its buffers hold
  input         trk_valid,
  output [17:0] trk_addr,              // the cell under the head
  output        trk_side,
  input         trk_bit,               // its bit, a clock after trk_addr
  input  [17:0] moof_cells,
  input  [22:0] moof_period,
  input         disk_wprot,            // the image is read-only: /WRTPRT
  input         disk_hd,               // the medium is high-density: $F
  output        trk_we,                // the drive records trk_wbit at trk_addr
  output        trk_wbit,
  output [17:0] trk_cells,             // the head's revolution, in cells
  output        arc_done,              // a recording ended: its side, cells, whole revolution
  output        arc_side,
  output [17:0] arc_start,
  output [17:0] arc_end,
  output        arc_whole,

  // the external drive's disk: the same interface
  input         disk2_in,
  output        disk2_eject,
  output  [6:0] disk2_cyl,
  input   [6:0] trk2_cyl,
  input         trk2_valid,
  output [17:0] trk2_addr,
  output        trk2_side,
  input         trk2_bit,
  input  [17:0] moof2_cells,
  input  [22:0] moof2_period,
  input         disk2_wprot,
  input         disk2_hd,
  output        trk2_we,
  output        trk2_wbit,
  output [17:0] trk2_cells,
  output        arc2_done,
  output        arc2_side,
  output [17:0] arc2_start,
  output [17:0] arc2_end,
  output        arc2_whole,

  // the SCSI disks' images: hps_io slots, one per disk
  input   [2:0] scsi_img_mounted,      // {CD, disk 1, disk 0}
  input  [31:0] scsi_img_blocks,       // img_size in 512-byte blocks
  output [95:0] scsi_io_lba,           // {CD, disk 1, disk 0}
  output  [2:0] scsi_io_rd,
  output  [2:0] scsi_io_wr,            // the CD's is 0: read only
  output [17:0] scsi_io_blk_cnt,       // {CD, disk 1, disk 0}: hps_io sd_blk_cnt
  input   [2:0] scsi_io_ack,
  input  [12:0] scsi_sd_buff_addr,
  input  [15:0] scsi_sd_buff_dout,
  output [47:0] scsi_sd_buff_din,      // {CD, disk 1, disk 0}
  input         scsi_sd_buff_wr,

  // the SCC's serial ports, as the board's 75175 receivers and 26LS30
  // drivers present them
  input   [5:0] scc_port_in,           // {A RxD, A HSKi, A GPi, B RxD, B HSKi, B GPi}
  output  [5:0] scc_port_out,          // {A TxD, A TxD enable, A HSKo, B TxD, B TxD enable, B HSKo}

  // debug
  output [31:0] dbg_addr,
  output  [2:0] dbg_fc,
  output        dbg_as_n,
  output        dbg_rw_n,
  output  [1:0] dbg_dsack_n,
  output        dbg_berr,
  output        dbg_halted,
  output        reset_out_n,           // the RESET instruction: the peripherals' reset
  output [31:0] dbg_via,               // {overlay, ramsiz, vsyncen_n, VIA1 IER, IFR, VIA2 IER, IFR}
  output [63:0] dbg_regs,              // {D6, D7}: the test manager's failure code and flags
  input    [1:0] dbg_coff,             // debug: {instruction cache off, data cache off}
  output [159:0] dbg_trg,              // debug: {D1, A1, A3, A5, A6} at a bus-error trigger
  output [56:0] dbg_exc,               // {an exception taken, its vector, the opcode, its PC}: PEXC and PTRP
  output [55:0] dbg_mmuf,              // debug: the PMMU's last fault
  output [96:0] dbg_rpr,               // debug: a format $A replay and its frame
  output [106:0] dbg_rpk,              // debug: each kernel data write as its cycle starts
  output [160:0] dbg_jtp,              // debug: every beat the kernel takes
  output [160:0] dbg_jte,              // debug: the PMMU's walker cycles and PFLUSHes
  output [63:0] dbg_cache,             // debug: {CDIS*, 0, CACR[13:0], instruction hits, data hits}
  output [63:0] dbg_swim,              // {the SWIM's 48, the drive's 16}
  output [15:0] dbg_fdhd2,             // the external drive's 16, as dbg_swim's low word
  output        dbg_swim_vread,        // the SWIM's valid data reads (PFLP counts them)
  output [63:0] dbg_adb,               // PADB: the transceiver's PIC, the line, the devices
  output [31:0] dbg_rtc,               // PRTC: the clock chip
  output [15:0] dbg_scsi,              // debug: the SCSI bus
  output [31:0] dbg_scc,               // debug: the SCC
  output [31:0] dbg_asc,               // debug: the ASC
  output  [1:0] dbg_fpu,               // debug: {the 68882 not idle, its APU running}
  output [35:0] dbg_pace,              // debug: the pace's per-instruction event
  output [15:0] audio_l,               // the ASC's channels, signed PCM after its volume
  output [15:0] audio_r
);

  // ---------------------------------------------------------- the bus
  wire [31:0] cpu_addr, cpu_dout, cpu_din;
  wire        ecs, cpu_as_n, cpu_ds_n, cpu_rw_n, berr, halted;
  wire  [2:0] cpu_fc, ipl_n;
  wire  [1:0] cpu_siz, dsack_n;
  wire        cpu_cdis;                // CDIS*: VIA2 PB0 low disables the caches

  // the devices' C16M enable; KCLK: the CPU's bus comes out of clk_k a clk later, the devices on phi2
  wire        c16_en = KCLK ? phi2 : phi1;
  tg68k #(.KCLK(KCLK)) cpu (
    .clk(clk), .clk_k(clk_k), .phi1(phi1), .phi2(phi2), .reset_n(reset_n),
    .ecs(ecs), .cpu_addr(cpu_addr), .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n), .cpu_rw_n(cpu_rw_n),
    .cpu_fc(cpu_fc), .cpu_siz(cpu_siz), .cpu_dout(cpu_dout), .cpu_din(cpu_din),
    .dsack_n(dsack_n), .berr(berr), .ipl_n(ipl_n), .cdis(cpu_cdis), .coff(dbg_coff), .pace_en(pace_en), .post_en(1'b1), .reset_out_n(reset_out_n), .halted(halted),
    .cbreq(), .cback(1'b0),                // no bursts: CBACK* is pulled up on the SE/30 and IIcx boards
    .dbg_d6(dbg_regs[63:32]), .dbg_d7(dbg_regs[31:0]), .dbg_trg(dbg_trg), .dbg_exc(dbg_exc), .dbg_cache(dbg_cache), .dbg_pace(dbg_pace), .dbg_mmuf(dbg_mmuf),
    .dbg_rpr(dbg_rpr), .dbg_rpk(dbg_rpk), .dbg_jtp(dbg_jtp), .dbg_jte(dbg_jte));

  assign dbg_addr = cpu_addr;  assign dbg_fc = cpu_fc;  assign dbg_as_n = cpu_as_n;
  assign dbg_rw_n = cpu_rw_n;  assign dbg_dsack_n = dsack_n;  assign dbg_berr = berr;

  // The programmer's switch: the 68030 takes level 7 on its transition (UM 8.1.9), the kernel
  // on the level, so a press is held from its edge to the level-7 acknowledge: one interrupt.
  reg         nmi_sw_q = 1'b1, nmi_req = 1'b0;
  wire        nmi_iack = !cpu_as_n && cpu_fc == 3'd7 && cpu_addr[19:16] == 4'hF && cpu_addr[3:1] == 3'd7;
  always @(posedge clk) begin
    nmi_sw_q <= nmi_n;
    if (!reset_n || nmi_iack) nmi_req <= 1'b0;
    else if (nmi_sw_q && !nmi_n) nmi_req <= 1'b1;
  end
  assign dbg_halted = halted;

  // ------------------------------------------------------------- GLUE
  wire        mem_early, rom_early;
  wire        ram_req, ram_we, ram_ack, rom_req, rom_ack, ram_refresh;
  wire [24:0] ram_addr;
  wire [31:0] ram_rdata;                   // mem_rdata, all ones from an empty bank (se30_simms)
                                           // GLUE's RAM and ROM data both: their acknowledges are
                                           // one signal, and GLUE takes the ROM's last
  wire  [3:0] ram_be;
  wire [31:0] ram_wdata;
  wire [ROM_AW-1:0] rom_addr;
  wire        via1_sel, via2_sel, scc_sel, scsi_sel, scsi_dack, asc_sel, swim_sel, exp_sel;
  wire        scsi_drq, scsi_irq;          // the 53C80's DRQ and IRQ
  wire        scsi_hs_wait;                // GLUE holding the CPU for DRQ
  wire [15:0] scsi_dbg;                    // se30_scsi's dbg, before bit 0 takes scsi_hs_wait
  wire        dev_strobe, dev_rw, e_clk, c3m_en, slot_sel, slot_irq_or_n;
  wire [12:0] dev_addr;
  wire  [7:0] dev_wdata;
  wire        vid_dsack0_n, irq6_n, vid_sel;
  wire        card_irq_n;                       // the IIcx's card in slot $9 (below)
  wire  [1:0] nb_dsack_n, nb_tm;              // the IIcx's NuChip: its termination and VIA2 PB5/PB4
  wire [31:0] nb_rdata;
  wire        nb_berr;
  wire  [3:0] slot_be;
  wire  [7:0] vid_dout;
  wire        fpu_sel;
  wire  [1:0] fpu_dsack_n;
  wire [31:0] fpu_rdata;

  wire        overlay, vid_page, vsyncen_n, via1_irq_n, via2_irq_n;   // the VIAs' pins, below
  wire  [1:0] ramsiz;
  wire  [7:0] dev_rdata;
  wire        scc_irq_n, scc_w_req_n;  // the SCC's /INT; its /W//REQ A and B, wired together
  wire  [7:0] scc_rdata;

  se30_glue #(.IICX(IICX), .ROM_AW(ROM_AW)) glue (
    .clk(clk), .c16_en(c16_en), .reset_n(reset_n),
    .cpu_addr(cpu_addr), .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n), .cpu_rw_n(cpu_rw_n), .cpu_fc(cpu_fc),
    .cpu_siz(cpu_siz), .cpu_dout(cpu_dout), .cpu_din(cpu_din),
    .dsack_n(dsack_n), .berr(berr), .ipl_n(ipl_n),
    .mem_early(mem_early), .rom_early(rom_early),
    .ram_req(ram_req), .ram_we(ram_we), .ram_addr(ram_addr), .ram_be(ram_be), .ram_wdata(ram_wdata),
    .ram_rdata(ram_rdata), .ram_ack(ram_ack), .ram_refresh(ram_refresh),
    .rom_req(rom_req), .rom_addr(rom_addr), .rom_rdata(ram_rdata), .rom_ack(rom_ack),
    .via1_sel(via1_sel), .via2_sel(via2_sel), .scc_sel(scc_sel), .scsi_sel(scsi_sel), .scsi_dack(scsi_dack),
    .asc_sel(asc_sel), .swim_sel(swim_sel), .exp_sel(exp_sel), .dev_strobe(dev_strobe), .dev_addr(dev_addr),
    .dev_rw(dev_rw), .dev_wdata(dev_wdata), .dev_rdata(dev_rdata), .scsi_drq(scsi_drq),
    .e_clk(e_clk), .c3m_en(c3m_en),
    .fpu_sel(fpu_sel), .fpu_dsack_n(fpu_dsack_n), .fpu_rdata(fpu_rdata),
    .slot_sel(slot_sel), .slot_dsack0_n(vid_sel ? vid_dsack0_n : 1'b1), .slot_rdata(vid_dout),
    .nb_dsack_n(nb_dsack_n), .nb_rdata(nb_rdata), .nb_berr(nb_berr), .slot_be(slot_be),
    .via1_irq_n(via1_irq_n), .via2_irq_n(via2_irq_n), .scc_irq_n(scc_irq_n), .nmi_n(!nmi_req),
    .slot_irq_n(IICX ? {5'b11111, card_irq_n} : {irq6_n, 5'b11111}), .slot_irq_or_n(slot_irq_or_n),
    .overlay(overlay), .ramsiz(ramsiz), .hsync_n(hsync_n), .dbg_hs_wait(scsi_hs_wait));

  // ------------------------------------------------------------ the FPU
  // the MC68882: clocked by C16M as the 68030 is, reset with the system; GLUE selects it
  se30_fpu #(
    .UROM_HEX({FPU_UCODE, "ucode.urom.hex"}), .NROM_HEX({FPU_UCODE, "ucode.nrom.hex"}),
    .ENTRY_HEX({FPU_UCODE, "ucode.entry.hex"}), .KROM_HEX({FPU_UCODE, "ucode.krom.hex"}),
    .NSEL_HEX({FPU_UCODE, "ucode.nsel.hex"}),
    .CVT_HEX({FPU_UCODE, "ucode.cvt.hex"}), .CVSEL_HEX({FPU_UCODE, "ucode.cvsel.hex"}), .TADJ_HEX({FPU_UCODE, "ucode.tadj.hex"})
  ) fpu (
    .clk(clk), .ce(c16_en), .reset(!(reset_n && reset_out_n)), .fast(1'b0),
    .cs(fpu_sel), .rw(cpu_rw_n), .a(cpu_addr[4:0]), .din(cpu_dout), .dout(fpu_rdata),
    .dsack_n(fpu_dsack_n),
    .dbg_exop(), .dbg_clocks(), .dbg_err(), .dbg_state(), .dbg_busy(dbg_fpu));

  // ------------------------------------------------- the memory port
  // one access a cycle, RAM or ROM by GLUE's decode; R/W is taken at the start, with ECS
  assign mem_start = ecs && mem_early;
  // KCLK: AS* comes out with ECS's clk, not after it; the request follows the start as today
  assign mem_req   = (ram_req || rom_req) && !(KCLK && ecs);
  // the SIMMs map RAM (8 to 64 MB) into the SDRAM; an empty bank reads all ones. The ROM sits at word $C00000.
  wire [24:0] ram_phys;
  wire        ram_empty, ram_empty_q;
  se30_simms simms (
    .clk(clk), .size(ram_size), .ramsiz(ramsiz), .ram_addr(ram_addr), .start(mem_start), .sel(!rom_early),
    .phys(ram_phys), .empty(ram_empty), .empty_q(ram_empty_q));
  assign ram_rdata = mem_rdata | {32{ram_empty_q}};

  assign mem_we    = !rom_early && ram_we && !ram_empty;
  assign mem_addr  = rom_early ? {4'b0011, {(21-ROM_AW){1'b0}}, rom_addr} : ram_phys;
  assign mem_be    = ram_be;
  assign mem_wdata = ram_wdata;
  assign ram_ack   = mem_ack;
  assign rom_ack   = mem_ack;

  // ------------------------------------------------------------- VIAs
  wire        via_reset_n = reset_n && reset_out_n;
  wire        adb_int_n, adb_sclk, adb_dio, via1_cb2_out, via1_cb2_oe;   // VIA1 and the ADB transceiver
  wire        rtc_d_out, rtc_d_oe, rtc_1hz, rtc_d;                       // VIA1 and the clock chip
  wire  [7:0] via1_rdata, via2_rdata, swim_rdata, asc_rdata, scsi_rdata;
  wire        asc_irq_n;
  wire  [7:0] via1_pa_out, via1_pa_oe, via1_pb_out, via1_pb_oe;
  wire  [7:0] via2_pa_out, via2_pa_oe, via2_pb_out, via2_pb_oe;
  wire  [6:0] via1_ifr, via1_ier, via2_ifr, via2_ier;
  wire        iix_id = IICX && iix;      // the IIx (Guide Table 4-5: PA6 low; the ROM tells the II from the IIx by PB3): box flag 1
  wire  [7:0] via1_pa_ext = {scc_w_req_n, !iix_id, 6'h3F};   // PA7 SCCWREQ*; PA6 the IIx's CPU.ID1 (low), else undriven; PA5-0 undriven (HDSEL, OVERLAY, SYNC out; PDS straps)
  wire  [7:0] via1_pb_ext = {4'b1111, adb_int_n, 2'b11, rtc_d};   // PB3 ADB-INT*, PB0 the clock's data; the rest undriven or outputs
  // the IIcx: IRQ*1 is slot $9's card; PB3 is open (reads 1), which with PA6's pull-up makes box flag 2
  // (the Model option's IIx: both low, box flag 1)
  wire  [7:0] via2_pa_ext = IICX ? {2'b11, 5'b11111, card_irq_n} : {2'b11, irq6_n, 5'b11111};   // RAMSIZ undriven; IRQ*6 the video's latch; IRQ*5-1 the empty PDS
  wire  [7:0] via2_pb_ext = IICX ? {2'b10, nb_tm, !iix_id, 3'b111} : 8'b1011_0111;   // PB6 SNDEXT* tied low; PB3 low on the SE/30, open on the IIcx, low on the IIx; PB5/PB4 the NuChip's status (the SE/30's empty PDS: high)
  wire  [7:0] via1_pa_pin = (via1_pa_oe & via1_pa_out) | (~via1_pa_oe & via1_pa_ext);
  wire  [7:0] via1_pb_pin = (via1_pb_oe & via1_pb_out) | (~via1_pb_oe & via1_pb_ext);
  wire  [7:0] via2_pa_pin = (via2_pa_oe & via2_pa_out) | (~via2_pa_oe & via2_pa_ext);
  wire  [7:0] via2_pb_pin = (via2_pb_oe & via2_pb_out) | (~via2_pb_oe & via2_pb_ext);
  assign      cpu_cdis    = !via2_pb_pin[0];               // PB0 is CDIS*: an input reads its pull-up
  // the IIcx's Shut Down drives /POWEROFF (PB2) low; on the SE/30 PB2 reaches only the PDS
  assign      poweroff_req = IICX && via2_pb_oe[2] && !via2_pb_out[2];
  assign overlay   = via1_pa_pin[4];
  assign vid_page  = via1_pa_pin[6];
  assign vsyncen_n = via1_pb_pin[6];
  assign ramsiz    = via2_pa_pin[7:6];
  assign dev_rdata = via1_sel ? via1_rdata : via2_sel ? via2_rdata : swim_sel ? swim_rdata :
                     asc_sel ? asc_rdata : (scsi_sel || scsi_dack) ? scsi_rdata : scc_sel ? scc_rdata : 8'h00;
  assign dbg_via   = {overlay, ramsiz, vsyncen_n, via1_ier, via1_ifr, via2_ier, via2_ifr};

  se30_via via1 (
    .clk(clk), .c16_en(c16_en), .reset_n(via_reset_n), .e_clk(e_clk),
    .sel(via1_sel), .strobe(dev_strobe), .rs(dev_addr[12:9]), .rw(dev_rw), .wdata(dev_wdata),
    .rdata(via1_rdata), .irq_n(via1_irq_n),
    .pa_in(via1_pa_pin), .pa_out(via1_pa_out), .pa_oe(via1_pa_oe),
    .pb_in(via1_pb_pin), .pb_out(via1_pb_out), .pb_oe(via1_pb_oe),
    .ca1(via2_pb_pin[7]),                                // VBLK*: VIA2's PB7, T1's output
    .ca2_in(rtc_1hz), .ca2_out(), .ca2_oe(),             // RTC-1HZ
    .cb1_in(adb_sclk), .cb1_out(), .cb1_oe(),            // ADB-SCLK: the transceiver clocks the shift register
    .cb2_in(adb_dio), .cb2_out(via1_cb2_out), .cb2_oe(via1_cb2_oe),   // ADB-DIO
    .dbg_ifr(via1_ifr), .dbg_ier(via1_ier));

  se30_via via2 (
    .clk(clk), .c16_en(c16_en), .reset_n(via_reset_n), .e_clk(e_clk),
    .sel(via2_sel), .strobe(dev_strobe), .rs(dev_addr[12:9]), .rw(dev_rw), .wdata(dev_wdata),
    .rdata(via2_rdata), .irq_n(via2_irq_n),
    .pa_in(via2_pa_pin), .pa_out(via2_pa_out), .pa_oe(via2_pa_oe),
    .pb_in(via2_pb_pin), .pb_out(via2_pb_out), .pb_oe(via2_pb_oe),
    .ca1(slot_irq_or_n),                                 // SLOTIRQ*: GLUE's OR of the slot lines
    .ca2_in(scsi_drq), .ca2_out(), .ca2_oe(),            // SCSIDRQ
    .cb1_in(asc_irq_n), .cb1_out(), .cb1_oe(),           // SNDINT*: the ASC's
    .cb2_in(scsi_irq), .cb2_out(), .cb2_oe(),            // SCSIIRQ
    .dbg_ifr(via2_ifr), .dbg_ier(via2_ier));

  // ------------------------------------------------------------- ADB
  wire        xcvr_pull, kbd_pull, mouse_pull;
  wire        adb_line = !(xcvr_pull | kbd_pull | mouse_pull);   // R31's pull-up, and everyone's pull-down
  wire [63:0] xcvr_dbg;
  wire [15:0] kbd_dbg, mouse_dbg;
  // falling edges on the line: ADB traffic at a glance
  reg  [15:0] adb_falls = 0;
  reg         adb_line_q = 1;
  always @(posedge clk) begin
    adb_line_q <= adb_line;
    if (adb_line_q && !adb_line) adb_falls <= adb_falls + 1'b1;
  end
  // debug: the ADB transceiver and devices
  assign dbg_adb = {xcvr_dbg[63:55], xcvr_dbg[54:47],
                    adb_line, adb_int_n, adb_sclk, adb_dio, via1_pb_pin[5], via1_pb_pin[4],
                    xcvr_pull, kbd_pull, mouse_pull,
                    kbd_dbg[15:12], mouse_dbg[15:12], kbd_dbg[11:4], adb_falls, 6'd0};

  se30_adb_xcvr xcvr (
    .clk(clk), .c16_en(c16_en), .c3m_en(c3m_en), .reset_n(via_reset_n),
    .pm_we(adb_pm_we), .pm_waddr(adb_pm_waddr), .pm_wdata(adb_pm_wdata),
    .st0(via1_pb_pin[4]), .st1(via1_pb_pin[5]), .int_n(adb_int_n), .sclk(adb_sclk),
    .via_cb2_out(via1_cb2_out), .via_cb2_oe(via1_cb2_oe), .dio(adb_dio),
    .line(adb_line), .pull(xcvr_pull), .dbg(xcvr_dbg));

  se30_adb_kbd kbd (
    .clk(clk), .reset(1'b0), .ps2_key(ps2_key), .line(adb_line), .pull(kbd_pull), .dbg(kbd_dbg));

  se30_adb_mouse mouse (
    .clk(clk), .reset(1'b0), .ps2_mouse(ps2_mouse), .line(adb_line), .pull(mouse_pull), .dbg(mouse_dbg));

  // ------------------------------------------------------------- RTC
  assign      rtc_d = rtc_d_oe ? rtc_d_out : 1'b1;

  se30_rtc rtc (
    .clk(clk), .timestamp(timestamp),
    .cs_n(via1_pb_pin[2]), .sck(via1_pb_pin[1]), .d_in(via1_pb_pin[0]),
    .d_out(rtc_d_out), .d_oe(rtc_d_oe), .one_hz(rtc_1hz),
    .h_we(pram_h_we), .h_addr(pram_h_addr), .h_wdata(pram_h_wdata), .h_raddr(pram_h_raddr),
    .h_rdata(pram_h_rdata), .pram_wr(pram_wr), .dbg(dbg_rtc));

  // ------------------------------------------------------------- ASC
  // the Apple Sound Chip: SNDINT* to VIA2 CB1; RESET* as the VIAs
  se30_asc asc (
    .clk(clk), .c16_en(c16_en), .reset_n(via_reset_n),
    .sel(asc_sel), .strobe(dev_strobe), .rw(dev_rw), .addr(dev_addr[11:0]), .wdata(dev_wdata),
    .rdata(asc_rdata), .irq_n(asc_irq_n), .audio_l(audio_l), .audio_r(audio_r), .dbg(dbg_asc));

  // ------------------------------------------------------------ SWIM
  wire  [3:0] swim_ph, swim_ph_oe;
  wire        enbl1_n, enbl2_n, fdhd_sense, fdhd2_sense;
  wire        swim_wrdata, swim_wrreq_n;                          // WR and /WRREQ, to both drives
  wire [47:0] swim_dbg;
  wire [15:0] fdhd_dbg;
  wire  [3:0] swim_ph_pin = (swim_ph_oe & swim_ph) | ~swim_ph_oe;   // a line the ISM makes an input reads its pull-up
  wire        swim_sense  = fdhd_sense & fdhd2_sense;               // RD: each drive's, 1 while not enabled
  assign dbg_swim = {swim_dbg, fdhd_dbg};

  se30_swim swim (
    .clk(clk), .iixx(1'b0), .c16_en(c16_en), .reset_n(via_reset_n),
    .sel(swim_sel), .strobe(dev_strobe), .rs(dev_addr[12:9]), .wdata(dev_wdata), .rdata(swim_rdata),
    .ph_out(swim_ph), .ph_oe(swim_ph_oe), .ph_in(swim_ph_pin),
    .enbl1_n(enbl1_n), .enbl2_n(enbl2_n), .sense(swim_sense),
    .wrdata(swim_wrdata), .wrreq_n(swim_wrreq_n), .hdsel(),        // HEDSEL goes to TP3 only
    .dbg(swim_dbg), .dbg_vread(dbg_swim_vread));

  se30_fdhd fdhd_int (
    .clk(clk), .c16_en(c16_en), .reset_n(reset_n),
    .enbl_n(enbl1_n), .ph(swim_ph_pin), .sel(via1_pa_pin[5]),
    .sense(fdhd_sense), .disk_in(disk_in), .eject(disk_eject),
    .cyl(disk_cyl), .trk_cyl(trk_cyl), .trk_valid(trk_valid), .trk_addr(trk_addr), .trk_side(trk_side), .trk_bit(trk_bit),
    .moof_cells(moof_cells), .moof_period(moof_period),
    .hd(disk_hd), .wprot(disk_wprot), .wrreq_n(swim_wrreq_n), .wrdata(swim_wrdata),
    .trk_we(trk_we), .trk_wbit(trk_wbit), .trk_cells(trk_cells),
    .arc_done(arc_done), .arc_side(arc_side), .arc_start(arc_start), .arc_end(arc_end), .arc_whole(arc_whole),
    .dbg(fdhd_dbg));

  // the external drive is a build option: EXT_DRIVE = 0 leaves the DB-19 empty (its RD reads 1)
  generate if (EXT_DRIVE) begin : ext
    se30_fdhd fdhd_ext (
      .clk(clk), .c16_en(c16_en), .reset_n(reset_n),
      .enbl_n(enbl2_n), .ph(swim_ph_pin), .sel(via1_pa_pin[5]),
      .sense(fdhd2_sense), .disk_in(disk2_in), .eject(disk2_eject),
      .cyl(disk2_cyl), .trk_cyl(trk2_cyl), .trk_valid(trk2_valid), .trk_addr(trk2_addr), .trk_side(trk2_side), .trk_bit(trk2_bit),
      .moof_cells(moof2_cells), .moof_period(moof2_period),
      .hd(disk2_hd), .wprot(disk2_wprot), .wrreq_n(swim_wrreq_n), .wrdata(swim_wrdata),
      .trk_we(trk2_we), .trk_wbit(trk2_wbit), .trk_cells(trk2_cells),
      .arc_done(arc2_done), .arc_side(arc2_side), .arc_start(arc2_start), .arc_end(arc2_end), .arc_whole(arc2_whole),
      .dbg(dbg_fdhd2));
  end else begin : noext
    assign fdhd2_sense = 1'b1;
    assign disk2_eject = 1'b0;
    assign disk2_cyl   = 7'd0;
    assign trk2_addr   = 18'd0;
    assign trk2_side   = 1'b0;
    assign dbg_fdhd2   = 16'd0;
    assign trk2_we     = 1'b0;
    assign trk2_wbit   = 1'b0;
    assign trk2_cells  = 18'd0;
    assign arc2_done   = 1'b0;
    assign arc2_side   = 1'b0;
    assign arc2_start  = 18'd0;
    assign arc2_end    = 18'd0;
    assign arc2_whole  = 1'b0;
  end endgenerate

  // ------------------------------------------------------------ video
  // the SE/30: slot $E, GLUE's slot select at $FExxxxxx; A16 picks the declaration ROM.
  // The IIcx: the Macintosh II Video Card in NuBus slot $9, behind the NuChip, a 32-bit port
  generate if (IICX) begin : g_iicx
    assign vid_sel = 1'b0;
    assign vid_dout = 8'h00; assign vid_dsack0_n = 1'b1; assign irq6_n = 1'b1;
    assign vidout = 1'b0;
    wire        card_sel, card_rw, card_ack, nb_tick;
    wire [19:0] card_addr;
    wire  [3:0] card_be;
    wire [31:0] card_wdata, card_rdata;
    wire [16:0] up_addr;                       // the card's upper-VRAM longword
    iicx_nuchip nuchip (
      .clk(clk), .reset_n(reset_n),
      .sel(slot_sel), .addr(cpu_addr), .rw(cpu_rw_n), .be(slot_be), .wdata(cpu_dout),
      .rdata(nb_rdata), .dsack_n(nb_dsack_n), .berr(nb_berr), .tm_pb54(nb_tm), .nb_tick(nb_tick),
      .card_sel(card_sel), .card_addr(card_addr), .card_rw(card_rw), .card_be(card_be),
      .card_wdata(card_wdata), .card_rdata(card_rdata), .card_ack(card_ack));
    nubus_tfb card (
      .clk(clk), .reset_n(reset_n), .nb_tick(nb_tick),
      .sel(card_sel), .rw(card_rw), .addr(card_addr), .be(card_be), .wdata(card_wdata),
      .rdata(card_rdata), .ack(card_ack), .irq_n(card_irq_n),
      .rom_we(cardrom_we), .rom_waddr(cardrom_waddr), .rom_wdata(cardrom_wdata),
      .up_req(vr_req), .up_we(vr_we), .up_addr(up_addr), .up_be(vr_be), .up_wdata(vr_wdata), .up_rdata(vr_rdata), .up_ack(vr_ack),
      .dbg(dbg_card),
      .clk_pix(clk_pix), .r(rgb[23:16]), .g(rgb[15:8]), .b(rgb[7:0]),
      .hs_n(hsync_n), .vs_n(vsync_n), .hblank(hblank), .vblank(vblank));
    assign vr_addr = 23'h500000 + {6'd0, up_addr};     // longword $500000 = word $A00000 = 20 MB

    // a debug trace, read over JTAG: the card's writes outside its VRAM, NuBus timeouts and
    // exceptions but A-line, F-line, interrupts and TRAPs; 1024 entries, the oldest overwritten
    reg  [63:0] tr_mem [0:1023];
    reg   [9:0] tr_wp = 10'd0;
    reg  [63:0] tr_q = 64'd0;
    reg         card_sel_q = 1'b0, nb_berr_q = 1'b0;
    wire  [7:0] exc_v   = dbg_exc[55:48];
    wire        tr_exc  = dbg_exc[56] && (exc_v != 8'd10) && (exc_v != 8'd11) && !((exc_v >= 8'd24) && (exc_v <= 8'd47));
    wire        tr_wr   = card_sel && !card_sel_q && !card_rw && (card_addr[19:18] != 2'b00);
    wire        tr_to   = nb_berr && !nb_berr_q;
    wire [63:0] tr_in   = tr_exc ? {2'd2, 6'd0, exc_v, dbg_exc[47:0]} :
                          tr_to  ? {2'd1, slot_be, cpu_fc, cpu_siz, 1'b0, cpu_addr[19:0], cpu_addr} :
                                   {2'd0, card_be, cpu_fc, cpu_siz, 1'b0, card_addr, card_wdata};
    always @(posedge clk) begin
      card_sel_q <= card_sel; nb_berr_q <= nb_berr;
      if (tr_exc || tr_to || tr_wr) begin tr_mem[tr_wp] <= tr_in; tr_wp <= tr_wp + 1'b1; end
      tr_q <= tr_mem[dbg_tr_addr];
    end
    assign dbg_tr_data = tr_q;
    assign dbg_tr_wptr = tr_wp;
  end else begin : g_se30
    assign vr_req = 1'b0; assign vr_we = 1'b0; assign vr_addr = 23'h0; assign vr_be = 4'h0; assign vr_wdata = 32'h0;
    assign card_irq_n = 1'b1; assign nb_dsack_n = 2'b11; assign nb_rdata = 32'h0; assign nb_berr = 1'b0; assign nb_tm = 2'b11;
    assign rgb = {24{~vidout}};
    assign dbg_card = 64'd0;
    assign dbg_tr_data = 64'd0; assign dbg_tr_wptr = 10'd0;
    assign vid_sel = slot_sel && (cpu_addr[31:24] == 8'hFE);
    se30_video #(.DECLROM_HEX(DECLROM_HEX), .V_TOTAL(V_TOTAL)) video (
      .clk(clk), .c16_en(c16_en), .reset_n(reset_n),
      .declrom_we(declrom_we), .declrom_waddr(declrom_waddr), .declrom_wdata(declrom_wdata),
      .sel(vid_sel), .as_n(cpu_as_n), .ds_n(cpu_ds_n), .rw(cpu_rw_n), .addr(cpu_addr[16:0]),
      .din(dev_wdata), .dout(vid_dout), .dsack0_n(vid_dsack0_n),
      .page(vid_page), .vsyncen_n(vsyncen_n),
      .vidout(vidout), .hsync_n(hsync_n), .vsync_n(vsync_n), .hblank(hblank), .vblank(vblank),
      .irq6_n(irq6_n));
  end endgenerate

  // ------------------------------------------------------------ SCSI
  // the 53C80 on GLUE's SCSI* ($50010000) and SCSIDACK* ($50012000, and $50006000 once DRQ is up)
  wire scsi_stb = dev_strobe && c16_en && (scsi_sel || scsi_dack);
  se30_scsi #(.CDROM_EN(CDROM_EN)) scsi (
    .clk(clk), .reset_n(via_reset_n), .sys_reset_n(reset_n),
    .cs(scsi_sel), .dack(scsi_dack), .rd(scsi_stb && dev_rw), .wr(scsi_stb && !dev_rw),
    .rs(dev_addr[6:4]), .wdata(dev_wdata), .rdata(scsi_rdata), .drq(scsi_drq), .irq(scsi_irq),
    .img_mounted(scsi_img_mounted), .img_blocks(scsi_img_blocks),
    .io_lba(scsi_io_lba), .io_rd(scsi_io_rd), .io_wr(scsi_io_wr), .io_blk_cnt(scsi_io_blk_cnt), .io_ack(scsi_io_ack),
    .sd_buff_addr(scsi_sd_buff_addr), .sd_buff_dout(scsi_sd_buff_dout), .sd_buff_din(scsi_sd_buff_din),
    .sd_buff_wr(scsi_sd_buff_wr), .dbg(scsi_dbg));
  // debug, bit 0: GLUE holding the CPU at $50006000 for DRQ
  assign dbg_scsi = {scsi_dbg[15:1], scsi_hs_wait};

  // ------------------------------------------------------------ SCC
  // the 8530 on GLUE's SCCEN* ($50004000): A1 is A/B, A2 is D/C; its reset is the core's power-on
  wire scc_stb = dev_strobe && c16_en && scc_sel;
  se30_scc scc (
    .clk(clk), .c16_en(c16_en), .c3m_en(c3m_en), .reset_n(reset_n),
    .stb(scc_stb), .rd(dev_rw), .a1(dev_addr[1]), .a2(dev_addr[2]), .wdata(dev_wdata), .rdata(scc_rdata),
    .irq_n(scc_irq_n),
    .vsync(via1_pa_pin[3]), .w_req_n(scc_w_req_n),
    .a_rxd(scc_port_in[5]), .a_hski(scc_port_in[4]), .a_gpi(scc_port_in[3]),
    .b_rxd(scc_port_in[2]), .b_hski(scc_port_in[1]), .b_gpi(scc_port_in[0]),
    .a_txd(scc_port_out[5]), .a_txd_en(scc_port_out[4]), .a_hsko(scc_port_out[3]),
    .b_txd(scc_port_out[2]), .b_txd_en(scc_port_out[1]), .b_hsko(scc_port_out[0]),
    .dbg(dbg_scc));

endmodule
