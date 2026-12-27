// iici_sdram.v - the SDRAM controller behind the IIci's MDU (SE30_PLAN.md
// "THE MacIIci TOP AND ITS SDRAM" and "COMPILE 5 REVIEWED PATH BY PATH, AND
// THE FIX", 2026-11-14: 100 MHz and the documented 5-clock RAM read).
//
// WHAT IT IS
//   se30_sdram.v's controller (its header has the board's lessons, all kept:
//   THE MASK IS ON A12/A11, single-location writes, THE DATA PINS ARE
//   LOADED A CLOCK AHEAD, the two read captures and THE TRAINING, THE
//   SECOND CHIP) at 100 MHz = 2 x clk_sys and given the MDU's ports: a long
//   or a burst of four for the CPU, a burst of eight for the RBV's screen
//   buffer, refresh in the MDU's window.  The raw experiment port and the
//   IIcx card's VRAM port are not here.
//
// WHY 100 MHz (it was 150 until compile 6): at 150 MHz, CL3, the chip's word
//   is certain at our pin for 3.27 ns and the I/O cell's capture needs 3.2
//   to 3.4 of it - setup + hold of the capture -0.11 ns at the slow 100C
//   corner, whatever the phase - and the 4.8 ns route between the core and
//   the pins left no room in 6.67 ns.  At 10 ns the eye is 6.0 ns (the
//   SE/30's is 6.6) and the read is still five clocks, because the MDU
//   terminates on m_soon and the CPU takes the long a clk_sys clock later.
//
// THE CHIP AT 100 MHz: CAS latency 2 (legal at 10 ns for both parts: tCK
//   min at CL2 7.5 ns W9825G6KH-6, 10 ns AS4C32M16SB-7), burst length 2,
//   single-location writes (MODE $0221); tRCD 21 ns = 3 clocks, tRP 3, tRAS
//   42 ns = 5, tRC 63 ns = 7, tRFC 63 = 7, tWR 2, tMRD 2.  Power-up: 200 us
//   of NOP, PRECHARGE ALL, eight AUTO REFRESH, LOAD MODE, the training.
//
// THE CPU'S READ (edges of clk; edge 0 is the clk_sys edge after which the
// MDU's m_req appears, with AS*, on the KCLK wrapper; the even edges are
// the clk_sys edges, 10 the fifth and 12 the sixth)
//    2  m_req taken and, the chip free, ACTIVE into the pins' registers on
//       the same edge (20 ns from the wrapper's kb_* registers through the
//       MDU's decode to the pins)
//    5  READ, auto-precharged (or the first of a burst's four), tRCD 3
//       after ACTIVE
//    9  m_soon, two clocks: the clk_sys edge at 10 sees it - the MDU's
//       termination clock for a 5-clock read (P0 + 100 ns)
//   10, 11  the two words out of the capture chain (dq_q, dq_r)
//   11  m_rdata and m_ack on the low word's own clock, the acknowledge
//       held two clocks: the clk_sys edge at 12 takes the long (the KCLK
//       wrapper takes data a clk_sys clock after the termination)
//   A burst's longs follow two clocks apart from the chip and leave three
//   apart (one clk_sys edge each), from a four-long buffer.  A write is
//   two WRITEs at 5 and 6 and acknowledged at the first (posted; the MDU
//   holds the next request for the acknowledge).
//
// THE VIDEO PORT: v_req (one clk_sys clock) asks for eight longs from
//   v_addr, one row (the RBV's bursts are 32-byte aligned): eight READs
//   two clocks apart; each long leaves on v_ack, three clocks apart.  The
//   CPU comes first at every decision.
//
// THE CPU INSIDE A VIDEO BURST (2026-11-15).  On the IIci the ROM and bank B
//   are not on the video's bus: a CPU cycle there never waits for the RBV.
//   Here they share the chip, and a request that arrived during a burst
//   waited out its 23 clocks (a ROM loop lost 12 % at 8 bits a pixel).  The
//   burst is now a background engine (v_run) with its row open in its own
//   chip bank, and a CPU request for ANOTHER chip bank (the MDU puts bank A
//   in chip bank 0, bank B in 1, the ROM in 3) starts at once, as if the
//   chip were free.  The rules, in clocks at which a command is decided
//   (t = the CPU's ACTIVE, k = a video READ):
//   - the video's READs go only on the clocks that take clk_sys's signals
//     (sample_en), where a fresh CPU request would start: the CPU has the
//     clock if it wants it, and no video READ is ever one clock before a
//     fresh ACTIVE.  THE MASK IS ON A12/A11: an ACTIVE's row bits there
//     would mask the second word of a READ decided the clock before;
//   - a CPU read's words are in dq_r at t + 8 and t + 9 (a burst's to
//     t + 15), a video READ's at k + 5 and k + 6: no video READ from t + 2
//     to t + 4 (a burst: to t + 10) - vblk;
//   - a write drives the data pins from t + 2 to t + 6 and its WRITEs put
//     the byte mask on A12/A11 at t + 3 and t + 4: the last video READ is
//     at t - 4 or before (the write waits, the video giving up its clocks
//     meanwhile) and the next at t + 6 or after;
//   - the video's ACTIVE is on a sample_en clock too, so a fresh ACTIVE is
//     two clocks from it (tRRD);
//   - a request for the video's own chip bank (bank A: the MDU holds those
//     for the burst's 20 CPU clocks), a refresh, the download and the disk
//     wait for the burst and its precharge, as before.
//
// REFRESH: two AUTO REFRESH (each to both chips) in each of the MDU's
//   windows (m_refresh, every 15.57 us: one per 7.79 us, inside tREFI's
//   7.81); a counter forces one if the windows stop (before the CPU
//   runs).
//
// THE READ CAPTURE: one I/O-cell register (dq_q) on A or B through a clock
//   control block, chosen by the training as in the SE/30; then dq_r on our
//   rising edge.  The chip's clock is clk + 2.50 ns, inverted at the pin.
//   The phases come from compile 6's measured pin paths (the same pins and
//   cells, plan item 8): the slow corners want the capture 0.43-2.80 ns
//   after our edge, the fast ones up to 1.29 after: A = clk + 1.667 ns
//   (slow silicon, by 1.1 ns or more), B = clk + 0.3125 ns (fast, by 1.0).
//   PROVISIONAL until scripts/sta_corners_iici.tcl has read them from a
//   100 MHz compile.
//
// PORTS: m_* the MDU's (clk_sys domain; iici_mdu.v), v_* the video port,
//   dl_* the HPS download, dk_* the floppy image's words (se30_sdram's
//   level handshakes), ready/cap_* the training's verdict.

`timescale 1ns/1ps

module iici_sdram #(
  parameter TR_READS_LOG2 = 16,
  parameter CLK_MHZ = 100              // clk, for the refresh's limit (the IIsi's is 80)
) (
  input             clk,               // 100 MHz, 2 x clk_sys
  input             clk_sdc,           // the chip's clock, inverted at the pin
  input             clk_capa,          // read-data capture A
  input             clk_capb,          // read-data capture B
  input             phi,               // the top's clk_sys toggle: where the clk_sys edges are
  input             reset_n,
  output            ready,
  output reg        cap_sel,
  output reg  [1:0] cap_ok,
  output reg [13:0] cap_fail_a,
  output reg [13:0] cap_fail_b,
  output reg        c1_ok,
  output reg [13:0] c1_fail,
  output     [31:0] dbg_state,         // the sequencer's state, for the probes (PSDR)

  // the MDU's port (clk_sys domain)
  input             m_req,             // one clk_sys clock
  input             m_we,
  input             m_burst,
  input      [24:0] m_addr,            // longword address
  input       [3:0] m_be,
  input      [31:0] m_wdata,
  output reg [31:0] m_rdata,
  output reg        m_ack,             // two clocks: one clk_sys edge
  output reg        m_soon,            // two clocks, two before a read's first m_ack: the long will be on m_rdata by the next clk_sys edge
  input             m_refresh,         // one clk_sys clock: the MDU's refresh window
  input             v_req,             // one clk_sys clock: eight longs from v_addr
  input      [24:0] v_addr,
  output reg [31:0] v_rdata,
  output reg        v_ack,

  // the download and the disk image (clk_sys domain, level handshakes)
  input             dl_req,
  input      [23:0] dl_addr,
  input      [15:0] dl_data,
  output reg        dl_ack,
  input             dk_req,
  input             dk_we,
  input      [23:0] dk_addr,
  input      [15:0] dk_wdata,
  output reg [15:0] dk_rdata,
  output reg        dk_ack,

  // the chip
  output            sd_clk,
  output            sd_cke,
  output reg [12:0] sd_addr,
  output reg  [1:0] sd_ba,
  inout      [15:0] sd_dq,
  output      [1:0] sd_dqm,
  output            sd_cs_n,
  output            sd_ras_n,
  output            sd_cas_n,
  output            sd_we_n
);

  localparam [3:0] CMD_INHIBIT   = 4'b1111,
                   CMD_NOP       = 4'b0111,
                   CMD_ACTIVE    = 4'b0011,
                   CMD_READ      = 4'b0101,
                   CMD_WRITE     = 4'b0100,
                   CMD_PRECHARGE = 4'b0010,
                   CMD_REFRESH   = 4'b0001,
                   CMD_LOAD_MODE = 4'b0000;
  // A9 = 1 single-location writes, A6-A4 = 010 CL2, A3 = 0 sequential, A2-A0 = 001 BL2
  localparam [12:0] MODE = 13'h0221;
  localparam INIT_PAUSE = 15'd20100;            // 201 us
  localparam [10:0] REF_FORCE = CLK_MHZ * 767 / 100;   // 7.67 us with no refresh: one now
  localparam T_RCD      = 4'd3;                 // READ/WRITE this many clocks after ACTIVE
  localparam ACT_BUSY   = 5'd8;                 // ACTIVE to the next ACTIVE or refresh: tRC 7 + 1
  localparam WR_BUSY    = 5'd10;                // a write's: the last WRITE (4) + 1 + tWR 2 + tRP 3
  localparam REF_BUSY   = 5'd8;                 // tRFC 7 + 1 (the second chip's copy)
  // a READ's first word is in dq_r this many clocks after the sequencer
  // decides the READ: the chip takes it a clock on, CL 2, the board's delays
  // (clock out, tAC, data in), dq_q, dq_r
  localparam [4:0] RD_LAT  = 5'd5;
  localparam [15:0] TR_W1 = 16'hA5C3, TR_W2 = 16'h5A3C;
  localparam  [1:0] TR_BANK = 2'd3;
  localparam [12:0] TR_ROW  = 13'd8191;
  localparam  [9:0] TR_COL  = 10'd510;
  localparam [17:0] TR_READS = 18'd1 << TR_READS_LOG2;

  reg  [3:0] cmd;
  assign {sd_cs_n, sd_ras_n, sd_cas_n, sd_we_n} = cmd;
  assign sd_dqm = sd_addr[12:11];
  assign sd_cke = 1'b1;

`ifdef SIMULATION
  assign sd_clk = ~clk_sdc;
`else
  altddio_out #(
    .extend_oe_disable("OFF"), .intended_device_family("Cyclone V"), .invert_output("OFF"),
    .lpm_hint("UNUSED"), .lpm_type("altddio_out"), .oe_reg("UNREGISTERED"),
    .power_up_high("OFF"), .width(1)
  ) sdclk_ddr (
    .datain_h(1'b0), .datain_l(1'b1), .outclock(clk_sdc), .dataout(sd_clk),
    .aclr(1'b0), .aset(1'b0), .oe(1'b1), .outclocken(1'b1), .sclr(1'b0), .sset(1'b0)
  );
`endif

  // The pins' registers are loaded by the sequencer itself: at 10 ns its
  // three levels of logic and the 4.8 ns route to the pins fit (at 6.67 ns
  // they did not: compile 5's -1.56).  The data pins are loaded a clock
  // ahead of their command, as in se30_sdram.
  reg [15:0] dq_out, dq_pre;
  reg        dq_oe, oe_pre;
  assign sd_dq = dq_oe ? dq_out : 16'hzzzz;
  always @(posedge clk or negedge reset_n)
    if (!reset_n) begin dq_out <= 0; dq_oe <= 0; end
    else begin dq_out <= dq_pre; dq_oe <= oe_pre; end

  wire clk_cap;
`ifdef SIMULATION
  assign clk_cap = cap_sel ? clk_capb : clk_capa;
`else
  altclkctrl #(
    .clock_type("Global Clock"), .intended_device_family("Cyclone V"),
    .ena_register_mode("falling edge"), .implement_in_les("OFF"),
    .number_of_clocks(4), .use_glitch_free_switch_over_implementation("OFF"),
    .width_clkselect(2), .lpm_type("altclkctrl")
  ) cap_clkctrl (
    .inclk({clk_capb, clk_capa, 2'b00}), .clkselect({1'b1, cap_sel}), .ena(1'b1), .outclk(clk_cap)
  );
`endif
  // Both captures are AFTER our edge (A = clk + 1.67 ns, B = clk + 0.31), so
  // dq_q goes straight to a register on our clock's next rising edge, 8.3 or
  // 9.7 ns on, for the 4.8 ns route from the pins - no falling-edge transfer
  // and no half-period consumers (compiles 5 and 6 at 150 MHz: dq_m's
  // consumers -0.75, then dq_q -> dq_w -2.03).  Every consumer reads dq_r
  // with a whole period.
  reg [15:0] dq_q, dq_r;
  always @(posedge clk_cap) dq_q <= sd_dq;
  always @(posedge clk) dq_r <= dq_q;

  // ------------------------------------------------ the inputs
  // phi toggles at every clk_sys edge: sample_en marks our clock that ends
  // at one (the second of our two edges after the last).
  reg        phi_q, phi_qq;
  // sample_en is a register (build model10: the XOR of phi_q and phi_qq was a level into the pins' registers,
  // -0.20 ns at slow 100C).  phi toggles every second clock, so this clock's (phi_q != phi_qq) is the last
  // clock's (phi_q == phi_qq); the simulation checks it every clock
  reg        se_r;
  always @(posedge clk) begin phi_q <= phi; phi_qq <= phi_q; se_r <= (phi_q == phi_qq); end
  wire       sample_en = se_r;
  // synthesis translate_off
  reg        se_run = 0;
  always @(posedge clk) begin
    se_run <= reset_n;
    if (se_run && reset_n && (se_r !== (phi_q != phi_qq)))
      $display("==== SE FAIL: sample_en's register is not phi_q != phi_qq, %0t", $time);
  end
  // synthesis translate_on
  // simulation only: the video's long and its acknowledge must never move on a clk_sys edge (below, where the
  // long leaves); +VRD_PLANT makes them (the long leaves ON the shared edge) - the watch's own test
`ifdef SIMULATION
  reg        vrd_plant;
  initial    vrd_plant = $test$plusargs("VRD_PLANT");
`else
  wire       vrd_plant = 1'b0;
`endif
  // synthesis translate_off
  reg        vrd_se_d = 0, vrd_run = 0;
  reg [32:0] vrd_prev = 0;
  always @(posedge clk) begin
    vrd_se_d <= sample_en; vrd_prev <= {v_ack, v_rdata}; vrd_run <= reset_n;
    if (vrd_run && reset_n && vrd_se_d && ({v_ack, v_rdata} !== vrd_prev))
      $display("==== VRD FAIL: the video's long or its acknowledge moved on a clk_sys edge, %0t", $time);
  end
  // synthesis translate_on
  reg        mq, vq, vq_q, rq, rq_q;
  reg        xm_we, xm_burst;
  reg [24:0] xm_addr, xv_addr;
  reg  [3:0] xm_be;
  reg [31:0] xm_wdata;
  reg        xs_dl_req, xs_dk_req, xs_dk_we;
  reg [23:0] xs_dl_addr, xs_dk_addr;
  reg [15:0] xs_dl_data, xs_dk_wdata;
  reg        m_pend, v_pend, r_pend;
  // Every input from clk_sys is taken at sample_en only: our edge that IS the
  // next clk_sys edge, 20 ns after the one that launched it (MacIIci.sdc's
  // multicycle).  The MDU's request acts on that same edge when the chip is
  // free (m_fresh, the sequencer's S_IDLE): ACTIVE is in the pins' registers
  // 20 ns after AS*.  A request that must wait is kept in xm_* (m_pend).
  wire       m_fresh = sample_en && m_req && !mq;
  always @(posedge clk) begin
    vq_q <= vq; rq_q <= rq;
    if (sample_en) begin
      mq <= m_req;
      if (m_req && !mq) begin xm_we <= m_we; xm_burst <= m_burst; xm_addr <= m_addr; xm_be <= m_be; xm_wdata <= m_wdata; end
      vq <= v_req; rq <= m_refresh;
      if (v_req && !vq) xv_addr <= v_addr;
      xs_dl_req <= dl_req; xs_dl_addr <= dl_addr; xs_dl_data <= dl_data;
      xs_dk_req <= dk_req; xs_dk_we <= dk_we; xs_dk_addr <= dk_addr; xs_dk_wdata <= dk_wdata;
    end
  end
  wire v_new = vq && !vq_q;
  wire r_new = rq && !rq_q;
  // the request the sequencer starts: the waiting one, else the fresh one
  wire        q_we    = m_pend ? xm_we    : m_we;
  wire        q_burst = m_pend ? xm_burst : m_burst;
  wire [24:0] q_addr  = m_pend ? xm_addr  : m_addr;
  wire  [3:0] q_be    = m_pend ? xm_be    : m_be;
  wire [31:0] q_wdata = m_pend ? xm_wdata : m_wdata;

  wire [25:0] a_word = {q_addr, 1'b0};
  wire [25:0] w_word = {xv_addr, 1'b0};

  // --------------------------------------------- the output pacing
  // Longs leave three clocks apart (two up, one down: one clk_sys edge each), from small
  // buffers: the CPU's four and the video's eight.
  reg [31:0] mb [0:3];
  reg  [2:0] mb_in, mb_out;
  reg [31:0] vb [0:7];
  reg  [3:0] vb_in, vb_out;
  reg  [1:0] m_hold, v_hold;           // the acknowledge's remaining clocks
  reg  [1:0] soon_hold;                // m_soon's remaining clocks
  reg        m_wack;                   // a write's acknowledge, to go out

  // --------------------------------------------------- the sequencer
  localparam [3:0] S_INIT = 4'd0, S_IDLE = 4'd1, S_RD = 4'd2, S_WR = 4'd3, S_DL = 4'd5, S_TRAIN = 4'd6, S_DK = 4'd7;
  reg  [3:0] state;
  reg  [3:0] state_n;                  // state's next value (blocking, within the clock)
  // the state one-hot and the sequencer idle with the chip free, registered from their next values (build
  // model10: the state's decode and busy_z were two of four levels into the pins' registers, -0.235 ns at
  // slow 100C; the header's three levels fit)
  reg        st_init, st_train, st_rd, st_wr, st_dl, st_dk, st_bad;
  reg        idle_z;                   // state == S_IDLE && busy_z
  reg  [4:0] seq;
  reg  [4:0] busy;
  reg  [4:0] busy_n;                   // busy's next value (blocking, within the clock)
  // seq's and init_cnt's comparisons for the pins' registers, registered from
  // their next values (compile 4: seq -> cmd -1.58, init_cnt -> sd_addr -1.45)
  reg  [4:0] seq_n;
  reg        f_s0, f_sR, f_sR1, f_geR, f_even;
  reg        f_sW, f_rd, f_rdq, f_rdq1, f_soon;   // seq is T_RCD + 2; at or past / at / one past T_RCD + RD_LAT; two before the first long
  reg [14:0] init_n;
  reg        ih_pause, ih_12, ih_3;
  reg        busy_z;                   // busy is 0 this clock (registered from busy_n)
  reg        ref_force;                // a refresh is overdue (registered)
  localparam [2:0] O_NONE = 3'd0, O_REF = 3'd1, O_VID = 3'd2, O_DL = 3'd3, O_DK = 3'd4, O_VRD = 3'd5;
  reg  [2:0] o_kind;                   // the other request, chosen a clock ahead
  reg  [2:0] o_kind_n;
  reg        o_ref, o_vid, o_dl, o_dk, o_vrd;   // o_kind one-hot (registered with it)
  reg        o_chip;
  reg  [1:0] o_ba;
  reg [12:0] o_row;
  reg [10:0] ref_cnt;
  reg  [1:0] ref_owed;                 // refreshes the MDU's window asked for
  reg [14:0] init_cnt;
  reg  [3:0] init_step;
  reg  [1:0] tr_step;
  reg        tr_pass, tr_c1;
  reg        c1_dup;
  reg  [2:0] c1_cmd;
  reg [12:0] c1_addr;
  reg [17:0] tr_n, tr_good;
  wire [17:0] tr_bad = TR_READS - tr_good;
  wire [13:0] tr_fail = (tr_bad > 18'd16383) ? 14'h3FFF : tr_bad[13:0];
  reg [15:0] tr_w1;
  reg        a_chip;
  reg  [1:0] a_bank;
  reg  [9:0] a_col;
  reg  [1:0] a_ent;                    // a burst's first long in its line
  reg  [2:0] a_n;                      // longs read so far (the READs issued)
  reg  [2:0] a_len;                    // longs to read: 1 or 4 (CPU), 8 (video)
  reg  [3:0] a_be;
  reg [31:0] a_wdata;
  reg  [3:0] rd_cnt;                   // words taken from dq_r
  reg        k_we_r;
  reg  [1:0] k_bank_r;
  reg  [8:0] k_col_r;
  reg [15:0] k_wdata_r;
  reg [15:0] hi_w;                     // a long's high word, waiting for its low one
  // the video burst, in the background (the header's THE CPU INSIDE A VIDEO BURST)
  reg        v_run;                    // a burst is under way, its precharge included
  reg  [1:0] v_bank;                   // its chip bank
  reg  [5:0] v_colb;                   // its row's columns, the top six bits
  reg  [3:0] v_n;                      // READs decided so far
  reg  [2:0] v_tail;                   // clocks left after the last READ (its two words and tRP)
  reg  [3:0] vblk, vblk_n;             // clocks for which no video READ may be decided
  reg        vrd_q1, vrd_q2, vrd_q3;   // a video READ was decided 1, 2, 3 clocks ago
  reg        vrd_w3;                   // ... any of the three: (vrd_q1 || vrd_q2 || vrd_q3), registered a clock
                                       //   ahead (build cache6 missed by 36 ps at slow -40C through their OR
                                       //   into sd_addr's register; this is the same signal, one level fewer)
  reg  [5:0] vt;                       // its words' way to dq_r: the high word at vt[4], the low at vt[5]
  reg [15:0] hi_v;
  // the CPU's request and the burst: another chip bank (or chip), and clear of the video's last READs
  wire       q_safe  = q_addr[24] || (q_addr[22:21] != v_bank);
  wire       q_gap   = q_we ? !vrd_w3 : !vrd_q1;
  wire       c_want  = m_pend || m_fresh;
  wire       c_go    = c_want && (!v_run || (q_safe && q_gap));
  // ... and the waiting request alone, from this clock's own registers: the READs' choice (below) is made on
  // the clocks between clk_sys's, where no fresh request can start
  wire       p_safe  = xm_addr[24] || (xm_addr[22:21] != v_bank);
  wire       p_gap   = xm_we ? !vrd_w3 : !vrd_q1;
  wire       p_go    = idle_z && m_pend && p_safe && p_gap;
  reg        vrd_fire;
  // which column each READ names: the CPU's burst wraps in its line
  wire [1:0] ent_n = a_ent + a_n[1:0];
  wire [9:0] col_n = {a_col[9:3], ent_n, 1'b0};
  // ... and the next READ's address and whether one is due, registered at the ACTIVE and at each READ (the
  // READs are two clocks apart; build rc1: a_n -> the column's adder -> sd_addr -0.07 ns at slow 100C)
  reg [12:0] rd_addr;
  reg [12:0] sa_ini, sa_tr, sa_cpu, sa_row, sa_rd, sa_wr, sa_dx;   // the address pins' sources (below)
  reg        rd_more;
  // synthesis translate_off
  always @(posedge clk) if (reset_n && state == S_RD && (rd_more !== (a_n < a_len) ||
                            (rd_more && rd_addr !== {2'b00, (a_n == a_len - 1'b1), col_n})))
    $display("==== RDA FAIL: the READ's registered address or due flag differs, %0t", $time);
  // synthesis translate_on

  assign ready = (state != S_INIT) && (state != S_TRAIN);

  integer i;
  always @(posedge clk or negedge reset_n)
    if (!reset_n) begin
      state <= S_INIT; st_init <= 1; st_train <= 0; st_rd <= 0; st_wr <= 0; st_dl <= 0; st_dk <= 0; st_bad <= 0; idle_z <= 0;
      o_ref <= 0; o_vid <= 0; o_dl <= 0; o_dk <= 0; o_vrd <= 0;
      init_cnt <= 0; init_step <= 0; seq <= 0; busy <= 0; busy_z <= 1; ref_force <= 0;
      o_kind <= O_NONE; o_chip <= 0; o_ba <= 0; o_row <= 0;
      f_s0 <= 1; f_sR <= 0; f_sR1 <= 0; f_geR <= 0; f_even <= 0; ih_pause <= 0; ih_12 <= 0; ih_3 <= 0;
      cmd <= CMD_INHIBIT; sd_addr <= 0; sd_ba <= 0; dq_pre <= 0; oe_pre <= 0;
      f_sW <= 0; f_rd <= 0; f_rdq <= 0; f_rdq1 <= 0; f_soon <= 0;
      m_ack <= 0; m_soon <= 0; soon_hold <= 0; m_rdata <= 0; v_ack <= 0; v_rdata <= 0; dl_ack <= 0; dk_ack <= 0; dk_rdata <= 0;
      ref_cnt <= 0; ref_owed <= 0; m_pend <= 0; v_pend <= 0;
      mb_in <= 0; mb_out <= 0; vb_in <= 0; vb_out <= 0; m_hold <= 0; v_hold <= 0; m_wack <= 0;
      v_run <= 0; v_bank <= 0; v_colb <= 0; v_n <= 0; v_tail <= 0; vblk <= 0; vrd_q1 <= 0; vrd_q2 <= 0; vrd_q3 <= 0; vrd_w3 <= 0; vt <= 0; hi_v <= 0;
      a_chip <= 0; a_bank <= 0; a_col <= 0; a_ent <= 0; a_n <= 0; a_len <= 0; a_be <= 0; a_wdata <= 0; rd_cnt <= 0; hi_w <= 0;
      rd_addr <= 0; rd_more <= 0;
      k_we_r <= 0; k_bank_r <= 0; k_col_r <= 0; k_wdata_r <= 0;
      cap_sel <= 0; cap_ok <= 0; tr_step <= 0; tr_pass <= 0; tr_c1 <= 0; tr_n <= 0; tr_good <= 0; tr_w1 <= 0;
      cap_fail_a <= 0; cap_fail_b <= 0; c1_ok <= 0; c1_fail <= 0;
      c1_dup <= 0; c1_cmd <= 3'b111; c1_addr <= 0;
    end else begin
      cmd <= CMD_NOP;
      c1_dup <= 0;
      busy_n = (busy != 0) ? busy - 1'b1 : 5'd0;
      seq_n = seq; init_n = init_cnt; state_n = state;
      vblk_n = (vblk != 0) ? vblk - 1'b1 : 4'd0;
      if (ref_cnt != 11'h7FF) ref_cnt <= ref_cnt + 1'b1;
      if (m_fresh) m_pend <= 1;
      if (v_new) v_pend <= 1;
      if (r_new) ref_owed <= 2'd2;
      if (!xs_dl_req) dl_ack <= 0;
      if (!xs_dk_req) dk_ack <= 0;

      // the acknowledges: one clk_sys edge each
      // each long is up for exactly two clocks, so exactly one clk_sys edge
      // takes it; the next may follow at once (a burst's longs come two
      // clocks apart from the chip: the acknowledge then stays up and
      // m_rdata changes under it between clk_sys edges)
      if (m_hold[1]) m_hold <= m_hold - 1'b1;
      else if (m_wack) begin m_wack <= 0; m_ack <= 1; m_hold <= 2'd2; end
      else if (mb_out != mb_in) begin m_rdata <= mb[mb_out[1:0]]; mb_out <= mb_out + 1'b1; m_ack <= 1; m_hold <= 2'd2; end
      else begin m_ack <= 0; m_hold <= 0; end
      if (v_hold[1]) v_hold <= v_hold - 1'b1;
      // (the video's long leaves only on our clock BETWEEN clk_sys edges (!sample_en), and so on every second
      // clock after it: v_rdata and v_ack never move on an edge the MDU samples them at.  Nothing forbade
      // a long from beginning on a shared edge, to be replaced on the very edge that took it - a hold path of
      // the two clock trees' skew, -0.36 ns in build cache13; the benches never saw one, and with the rule
      // their results are unchanged.  The MDU takes each long at the clk_sys edge it took it before.)
      else if (vb_out != vb_in && (sample_en == vrd_plant)) begin v_rdata <= vb[vb_out[2:0]]; vb_out <= vb_out + 1'b1; v_ack <= 1; v_hold <= 2'd2; end
      else begin v_ack <= 0; v_hold <= 0; end
      if (soon_hold != 0) begin soon_hold <= soon_hold - 1'b1; if (soon_hold == 2'd1) m_soon <= 0; end

      // the state one-hot (st_*, idle_z): the branches are exclusive
        if (st_init) begin
          init_n = init_cnt + 1'b1;
          case (init_step)
            4'd0:  if (ih_pause) begin init_step <= 1; init_n = 0; end
            4'd1:  begin
              cmd <= CMD_PRECHARGE; init_step <= 2; init_n = 0;
              c1_dup <= 1; c1_cmd <= CMD_PRECHARGE[2:0]; c1_addr <= 13'h1C00;
            end
            4'd10: if (ih_12) begin
              cmd <= CMD_LOAD_MODE; sd_ba <= 0; init_step <= 11; init_n = 0;
              c1_dup <= 1; c1_cmd <= CMD_LOAD_MODE[2:0]; c1_addr <= MODE;
            end
            4'd11: if (ih_3) begin
              state_n = S_TRAIN; tr_step <= 0; tr_pass <= 0; tr_c1 <= 0; tr_n <= 0; tr_good <= 0; seq_n = 0; cap_sel <= 0;
            end
            default: if (ih_12) begin
              cmd <= CMD_REFRESH; init_step <= init_step + 1'b1; init_n = 0;
              c1_dup <= 1; c1_cmd <= CMD_REFRESH[2:0]; c1_addr <= 13'h1800;
            end
          endcase
        end

        // the training: se30_sdram's, at this clock's numbers - ACTIVE at
        // 0, the column command at T_RCD, a read's words from dq_r at
        // T_RCD + RD_LAT and + 1, the next ACTIVE after tRC
        if (st_train) begin
          seq_n = seq + 1'b1;
          case (tr_step)
            2'd0: begin
              if (f_s0) begin cmd <= {tr_c1, CMD_ACTIVE[2:0]}; sd_ba <= TR_BANK; end
              if (f_sR) begin cmd <= {tr_c1, CMD_WRITE[2:0]}; sd_ba <= TR_BANK; end
              if (f_sR1) begin cmd <= {tr_c1, CMD_WRITE[2:0]}; sd_ba <= TR_BANK; end
              if (seq == 5'd14) begin tr_step <= 1; seq_n = 0; end
            end
            2'd1: begin
              if (f_s0) begin cmd <= {tr_c1, CMD_ACTIVE[2:0]}; sd_ba <= TR_BANK; end
              if (f_sR) begin cmd <= {tr_c1, CMD_READ[2:0]}; sd_ba <= TR_BANK; end
              if (f_rdq) tr_w1 <= dq_r;
              if (f_rdq1) begin
                if (tr_w1 == TR_W1 && dq_r == TR_W2) tr_good <= tr_good + 1'b1;
                tr_n <= tr_n + 1'b1;
              end
              if (seq == 5'd15) begin seq_n = 0; if (tr_n == TR_READS) tr_step <= 2; end   // after the takes
            end
            default: begin
              if (seq == 0) begin
                if (tr_c1) begin c1_ok <= (tr_fail == 0); c1_fail <= tr_fail; end
                else if (!tr_pass) begin cap_ok[1] <= (tr_fail == 0); cap_fail_a <= tr_fail; cap_sel <= 1; end
                else begin
                  cap_ok[0] <= (tr_fail == 0); cap_fail_b <= tr_fail;
                  cap_sel <= (cap_fail_a == 0) ? 1'b0 : (tr_fail == 0) ? 1'b1 : (tr_fail < cap_fail_a);
                end
                tr_n <= 0; tr_good <= 0;
              end
              if (seq == 5'd20) begin
                seq_n = 0;
                if (tr_c1) begin state_n = S_IDLE; ref_cnt <= 0; busy_n = 0; end
                else if (!tr_pass) begin tr_pass <= 1; tr_step <= 1; end
                else begin tr_c1 <= 1; tr_step <= 0; end
              end
            end
          endcase
        end

        // the CPU first, then an overdue refresh, the video, a refresh owed,
        // then the download and the disk
        // The CPU's request decides on the edge that takes it (the 5-clock
        // read needs ACTIVE at 2); every other request was chosen a clock ahead
        // (o_*, below) and the chip's readiness too (busy_z): the first
        // compile's -2.0 ns was this arbitration into sd_addr's I/O cells.
        // idle_z is (state == S_IDLE && busy_z), registered; o_* one-hot.
        if (idle_z) begin
            if (c_go) begin
              cmd <= {a_word[25], CMD_ACTIVE[2:0]}; sd_ba <= a_word[23:22];
              a_chip <= a_word[25]; a_bank <= a_word[23:22]; a_col <= {a_word[24], a_word[8:0]};
              a_ent <= q_addr[1:0]; a_n <= 0; rd_cnt <= 0; a_len <= q_burst ? 3'd4 : 3'd1;
              rd_more <= 1'b1; rd_addr <= {2'b00, !q_burst, a_word[24], a_word[8:3], q_addr[1:0], 1'b0};
              a_be <= q_be; a_wdata <= q_wdata;
              m_pend <= 0; seq_n = 1;
              // the next ACTIVE: tRC, or a burst's last READ + 2 + tRP
              busy_n = q_we ? WR_BUSY : q_burst ? 5'd15 : ACT_BUSY;
              state_n = q_we ? S_WR : S_RD;
              // inside a video burst: its next READ at t + 5 (a burst of four: t + 11; a write: t + 6)
              vblk_n = q_we ? 4'd5 : q_burst ? 4'd10 : 4'd4;
            end else if (o_ref) begin
              cmd <= CMD_REFRESH; busy_n = REF_BUSY; ref_cnt <= 0;
              if (ref_owed != 0) ref_owed <= ref_owed - 1'b1;
              c1_dup <= 1; c1_cmd <= CMD_REFRESH[2:0];
            end else if (o_vid) begin
              // the video's row, opened; its READs are the engine's, below.  One clock busy: the choice
              // below is a clock stale
              cmd <= {o_chip, CMD_ACTIVE[2:0]}; sd_ba <= o_ba;
              v_run <= 1; v_bank <= w_word[23:22]; v_colb <= {w_word[24], w_word[8:4]}; v_n <= 0;
              v_pend <= 0; busy_n = 5'd1; vblk_n = 4'd2;      // tRCD: the first READ at + 3 or after
            end else if (o_dl || o_dk) begin
              cmd <= {o_chip, CMD_ACTIVE[2:0]}; sd_ba <= o_ba;
              seq_n = 1;
              if (o_dl) begin busy_n = WR_BUSY; state_n = S_DL; end
              else begin                                     // O_DK
                k_we_r <= xs_dk_we; k_bank_r <= xs_dk_addr[23:22]; k_col_r <= xs_dk_addr[8:0]; k_wdata_r <= xs_dk_wdata;
                busy_n = xs_dk_we ? WR_BUSY : ACT_BUSY; state_n = S_DK;
              end
            end
        end

        // a CPU read, a long or a burst of four: READs two clocks apart
        // from T_RCD, the last auto-precharged; the words from dq_r at
        // T_RCD + RD_LAT on, one a clock
        if (st_rd) begin
          seq_n = seq + 1'b1;
          if (f_geR && f_even && rd_more) begin
            cmd <= {a_chip, CMD_READ[2:0]}; sd_ba <= a_bank;
            a_n <= a_n + 1'b1;
            rd_more <= (a_n + 1'b1 < a_len);
            rd_addr <= {2'b00, (a_n + 1'b1 == a_len - 1'b1), a_col[9:3], a_ent + a_n[1:0] + 2'd1, 1'b0};
          end
          // m_soon two clocks before the first long's m_ack (the clock its
          // low word arrives, T_RCD + RD_LAT + 1): whichever clk_sys edge
          // sees it, the long is on m_rdata by the next
          if (f_soon) begin m_soon <= 1; soon_hold <= 2'd2; end
          if (f_rd) begin
            rd_cnt <= rd_cnt + 1'b1;
            if (!rd_cnt[0]) hi_w <= dq_r;
            else begin
              // the first long straight out, on its own clock (the MDU's
              // edge follows); a burst's others through the buffer
              if (!m_hold[1] && !m_wack && mb_out == mb_in) begin m_rdata <= {hi_w, dq_r}; m_ack <= 1; m_hold <= 2'd2; end
              else begin mb[mb_in[1:0]] <= {hi_w, dq_r}; mb_in <= mb_in + 1'b1; end
            end
            if (rd_cnt == {a_len, 1'b0} - 4'd1) state_n = S_IDLE;
          end
        end

        // a CPU write: two single-location WRITEs, the second auto-
        // precharged, acknowledged at the first (posted)
        if (st_wr) begin
          seq_n = seq + 1'b1;
          if (f_sR) begin
            cmd <= {a_chip, CMD_WRITE[2:0]}; sd_ba <= a_bank;
            m_wack <= 1;
          end
          if (f_sR1) begin
            cmd <= {a_chip, CMD_WRITE[2:0]}; sd_ba <= a_bank;
          end
          if (f_sW) state_n = S_IDLE;                       // busy holds the next ACTIVE for tWR + tRP
        end

        if (st_dl) begin
          seq_n = seq + 1'b1;
          if (f_sR) begin cmd <= CMD_WRITE; sd_ba <= xs_dl_addr[23:22]; dl_ack <= 1; end
          if (f_sR1) state_n = S_IDLE;
        end

        if (st_dk) begin
          seq_n = seq + 1'b1;
          if (f_sR) begin
            cmd <= k_we_r ? CMD_WRITE : CMD_READ; sd_ba <= k_bank_r;
            if (k_we_r) dk_ack <= 1;
          end
          if (k_we_r && f_sR1) state_n = S_IDLE;
          // the read stays one clock past its acknowledge: the other requests are chosen a clock ahead (o_kind),
          // and back in S_IDLE on the acknowledge's own edge with the chip already free (ACT_BUSY is the read's
          // length at 100 MHz) the same request was issued again - its late second acknowledge then answered the
          // requester's NEXT word with this one (the floppy image read back a word behind: the first board boot's
          // Sad Mac, 2026-11-14)
          if (!k_we_r && f_rdq) begin dk_rdata <= dq_r; dk_ack <= 1; end
          if (!k_we_r && f_rdq1) state_n = S_IDLE;
        end

        if (st_bad) state_n = S_IDLE;


      // the video burst's READs, chosen a clock ahead (O_VRD, below), unless the CPU has this clock: it
      // starts, or it is waiting for its gap after the video's last READ.  Its words by their tags.
      vrd_fire = o_vrd && !(idle_z && c_want && q_safe);
      if (vrd_fire) begin
        cmd <= {o_chip, CMD_READ[2:0]}; sd_ba <= o_ba;
        v_n <= v_n + 1'b1;
        if (v_n == 4'd7) v_tail <= 3'd4;        // the last READ's words and tRP: the row's bank is free at + 6
      end
      vrd_q1 <= vrd_fire; vrd_q2 <= vrd_q1; vrd_q3 <= vrd_q2;
      vrd_w3 <= vrd_fire || vrd_q1 || vrd_q2;
      vt <= {vt[4:0], vrd_fire};
      if (vt[4]) hi_v <= dq_r;
      if (vt[5]) begin vb[vb_in[2:0]] <= {hi_v, dq_r}; vb_in <= vb_in + 1'b1; end
      if (v_run && v_n == 4'd8) begin
        if (v_tail != 0) v_tail <= v_tail - 1'b1; else v_run <= 0;
      end
      vblk <= vblk_n;

      // the data pins' next clock
      oe_pre <= 1'b0;
      if (st_train && tr_step == 2'd0) begin oe_pre <= 1'b1; dq_pre <= f_sR ? TR_W2 : TR_W1; end
      if (st_wr)            begin oe_pre <= 1'b1; dq_pre <= f_geR ? a_wdata[15:0] : a_wdata[31:16]; end
      if (st_dl)            begin oe_pre <= 1'b1; dq_pre <= xs_dl_data; end
      if (st_dk && k_we_r)  begin oe_pre <= 1'b1; dq_pre <= k_wdata_r; end
      if (c1_dup) cmd <= {1'b1, c1_cmd};

      // the address pins: one flat AND-OR of their sources, which are exclusive (simulation checks), not
      // nine last-wins writers in a chain (build rc2: st_rd -> sd_addr[8] -1.05 ns through six levels).
      // A12/A11 are DQM (00 on every clock but the initialisation's, 11); A10-A0 matter only with a command
      sa_ini = !st_init ? 13'd0 : c1_dup ? c1_addr : (init_step == 4'd10 && ih_12) ? MODE
             : (init_step == 4'd1) ? 13'h1C00 : 13'h1800;
      sa_tr  = !st_train ? 13'd0
             : (tr_step == 2'd0) ? (f_sR1 ? {2'b00, 1'b1, TR_COL | 10'd1} : f_sR ? {2'b00, 1'b0, TR_COL} : f_s0 ? TR_ROW : 13'd0)
             : (tr_step == 2'd1) ? (f_sR ? {2'b00, 1'b1, TR_COL} : f_s0 ? TR_ROW : 13'd0) : 13'd0;
      sa_cpu = (idle_z && c_go) ? a_word[21:9] : 13'd0;
      sa_row = ((idle_z && !c_go && (o_vid || o_dl || o_dk)) || vrd_fire) ? o_row : 13'd0;
      sa_rd  = (st_rd && f_geR && f_even && rd_more) ? rd_addr : 13'd0;
      sa_wr  = !st_wr ? 13'd0 : f_sR1 ? {~a_be[1:0], 1'b1, a_col | 10'd1} : f_sR ? {~a_be[3:2], 1'b0, a_col} : 13'd0;
      sa_dx  = (st_dl && f_sR) ? {2'b00, 1'b1, 1'b0, xs_dl_addr[8:0]} : (st_dk && f_sR) ? {2'b00, 1'b1, 1'b0, k_col_r} : 13'd0;
      sd_addr <= sa_ini | sa_tr | sa_cpu | sa_row | sa_rd | sa_wr | sa_dx;
      // synthesis translate_off
      if (reset_n && ((idle_z && c_go) + (idle_z && !c_go && (o_vid || o_dl || o_dk)) + vrd_fire
                      + (st_rd && f_geR && f_even && rd_more) + (st_wr && (f_sR || f_sR1))
                      + (st_dl && f_sR) + (st_dk && f_sR) + st_init + st_train) > 1)
        $display("==== SA FAIL: two address sources on one clock, %0t", $time);
      // synthesis translate_on
      busy <= busy_n; busy_z <= (busy_n == 0);
      state <= state_n; idle_z <= (state_n == S_IDLE) && (busy_n == 0);
      st_init <= (state_n == S_INIT); st_train <= (state_n == S_TRAIN); st_rd <= (state_n == S_RD);
      st_wr <= (state_n == S_WR); st_dl <= (state_n == S_DL); st_dk <= (state_n == S_DK);
      st_bad <= (state_n != S_INIT) && (state_n != S_IDLE) && (state_n != S_TRAIN) && (state_n != S_RD) &&
                (state_n != S_WR) && (state_n != S_DL) && (state_n != S_DK);
      seq <= seq_n;
      f_s0 <= (seq_n == 5'd0); f_sR <= (seq_n == T_RCD); f_sR1 <= (seq_n == T_RCD + 5'd1);
      f_geR <= (seq_n >= T_RCD); f_even <= (seq_n[0] == T_RCD[0]);   // a READ clock: T_RCD and every second one after
      f_sW <= (seq_n == T_RCD + 5'd2); f_rd <= (seq_n >= T_RCD + RD_LAT); f_rdq <= (seq_n == T_RCD + RD_LAT);
      f_rdq1 <= (seq_n == T_RCD + RD_LAT + 5'd1); f_soon <= (seq_n == T_RCD + RD_LAT - 5'd1);
      init_cnt <= init_n;
      ih_pause <= (init_n == INIT_PAUSE); ih_12 <= (init_n == 15'd12); ih_3 <= (init_n == 15'd3);
      // the next clock's other request, chosen now: refresh, the video,
      // the download, the disk (a clock stale: the issued one's flag clears
      // while the chip is busy, so it is never issued twice)
      ref_force <= (ref_cnt >= REF_FORCE);
      // (the video before a refresh that is merely owed: the RBV's FIFO is draining while it waits, and
      // the refresh has the rest of its window; an overdue refresh still comes first)
      // While a burst runs only its READs are chosen, for the clocks that take clk_sys's signals (this
      // clock does not: the next does); its ACTIVE likewise.
      o_kind_n = O_NONE;
      if (v_run) begin
        if (!sample_en && v_n != 4'd8 && vblk <= 4'd1 && !p_go) begin
          o_kind_n = O_VRD; o_chip <= 1'b0; o_ba <= v_bank; o_row <= {2'b00, (v_n == 4'd7), v_colb, v_n[2:0], 1'b0};
        end
      end
      else if (ref_force) begin o_kind_n = O_REF; end
      else if (v_pend) begin
        if (!sample_en) begin o_kind_n = O_VID; o_chip <= w_word[25]; o_ba <= w_word[23:22]; o_row <= w_word[21:9]; end
      end
      else if (ref_owed != 0) begin o_kind_n = O_REF; end
      else if (xs_dl_req && !dl_ack) begin o_kind_n = O_DL; o_chip <= 1'b0; o_ba <= xs_dl_addr[23:22]; o_row <= xs_dl_addr[21:9]; end
      else if (xs_dk_req && !dk_ack) begin o_kind_n = O_DK; o_chip <= 1'b0; o_ba <= xs_dk_addr[23:22]; o_row <= xs_dk_addr[21:9]; end
      o_kind <= o_kind_n;
      o_ref <= (o_kind_n == O_REF); o_vid <= (o_kind_n == O_VID); o_dl <= (o_kind_n == O_DL);
      o_dk <= (o_kind_n == O_DK); o_vrd <= (o_kind_n == O_VRD);
    end

  // simulation only: +PINTRACE=<file> writes the pins' registers and the ports' outputs every clock (the
  // controller's changes are checked as an identical trace, clock for clock)
  // synthesis translate_off
  integer pt_fd = 0;
  reg [8*256-1:0] pt_name;
  initial if ($value$plusargs("PINTRACE=%s", pt_name)) pt_fd = $fopen(pt_name, "w");
  always @(posedge clk) if (pt_fd != 0 && reset_n)
    $fwrite(pt_fd, "%h %h %h %h %h %h %h %h %h %h %h %h\n", cmd, sd_ba, sd_addr, dq_out, dq_oe, m_ack, m_soon, m_rdata, v_ack, v_rdata, dk_ack, dl_ack);
  // synthesis translate_on

  // the probes' view of the sequencer (PSDR)
  assign dbg_state = {v_run ? 4'd4 : state, busy, busy_z, m_pend, v_pend, mq, vq, m_wack, m_ack, m_hold, mb_in, mb_out, a_n, rd_cnt, ready};   // (4: a video burst)

endmodule
