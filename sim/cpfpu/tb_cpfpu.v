// tb_cpfpu.v - item 7d (SE30_PLAN.md 8.9.4): the 68030 and the MC68882 on
// the bus - the kernel, the wrapper, GLUE and rtl/fpu/se30_fpu.v - running
// FPU instructions out of RAM.
//
// WHAT THIS PROVES (when it passes)
//   The MPU's side of the coprocessor protocol (docs/cp030_mpu_protocol.md,
//   030 UM Section 10): gen_program.py's program - FNOP, FMOVE of a control
//   register from an immediate, FMOVE in from Dn and from an immediate
//   (the CA = 0 form), register to register, stores to memory and to Dn,
//   FMOVEM in both directions, FTST and a taken FBcc, a store with an
//   absolute address after the command word, FSAVE and FRESTORE - runs to
//   its end marker with every result in RAM as expected, by CIR cycles to
//   CPU space $22000-$2201F (counted), and takes no exception.
//
//   Until the kernel speaks the protocol (8.9.4 stage B) it FAILS on the
//   first instruction: the kernel takes the F-line at decode ($DEAD000B at
//   the marker) with no CIR cycle at all.
//
//   The stage programs (gen_program.py b1, b2, b3a-c, b4, b5a-d) each cover one
//   part of stage B with their own checks; exceptions they expect have
//   handlers that file the frames. Two aids, set by inject.txt, stand in
//   for what the 68882 alone cannot provoke (B3): the reserved primitive
//   $0B00 answering one instruction's first response read (the MPU's
//   protocol violation), and VIA1's IRQ raised at a come-again or an
//   FSAVE's not-ready (interrupts inside a dialog), dropped when the
//   handler writes $3F00 - or, for an instruction's address there, at
//   that instruction's first released-while-running null (B5). A third
//   number, unless all ones, is how many CPU-space cycles to anything but
//   the 68882 (IDs 2-7, IACKs) the run must make (B5). The rest (B5c) are
//   addresses whose first access, data or program, the bench bus-errors.
//   +trace prints bus cycles and micro-states,
//   +ntr=N the first N bus cycles (400 by default).
//
// CLOCKING AND MEMORY: as sim/system (tb_se30_system.v): clk 2 x C16M,
//   GLUE and the FPU on phi1, a 32-bit RAM model acknowledging a clock
//   after the request.

`timescale 1ns/1ps

module tb_cpfpu;

  reg clk = 0;
  always #15.9574 clk = ~clk;              // 31.3344 MHz
  reg phi = 0;
  always @(posedge clk) phi <= ~phi;
  wire phi1 = !phi, phi2 = phi;
  reg reset_n = 0;

  // ------------------------------------------------------------ the bus
  wire [31:0] cpu_addr, cpu_dout, cpu_din;
  wire        cpu_as_n, cpu_ds_n, cpu_rw_n, berr, reset_out_n, halted;
  wire        glue_berr;
  reg         berr_inj = 0;                // an injected bus error (B5c; below)
  wire        post_en;                     // the write pending buffer, off for a run that faults a write (below)
  assign berr = glue_berr | berr_inj;
  wire  [2:0] cpu_fc, ipl_n;
  wire  [1:0] cpu_siz, dsack_n;

  wire [56:0] cpu_exc;                     // {an exception taken, its vector, opcode, PC}
  wire [55:0] cpu_mmuf;                    // the PMMU's last fault (PBER, KNOWN ISSUES 8)
  tg68k cpu (
    .clk(clk), .phi1(phi1), .phi2(phi2), .reset_n(reset_n),
    .cpu_addr(cpu_addr), .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n), .cpu_rw_n(cpu_rw_n),
    .cpu_fc(cpu_fc), .cpu_siz(cpu_siz), .cpu_dout(cpu_dout), .cpu_din(cpu_din),
    .dsack_n(dsack_n), .berr(berr), .ipl_n(ipl_n), .cdis(1'b0), .coff(2'b00), .pace_en(1'b1), .post_en(post_en), .reset_out_n(reset_out_n), .halted(halted),
    .dbg_exc(cpu_exc), .dbg_mmuf(cpu_mmuf));
  // what the probe deck's PBER captures at each bus-error exception
  // (KNOWN ISSUES 8): the fault the PMMU reports as the exception is taken
  always @(posedge clk) if (cpu_exc[56] && cpu_exc[55:48] == 8'd2)
    $display("PBER: opcode %h at %h, fault at %h %s FC=%0d insn=%0d MMUSR=%h pending mmu=%0d bus=%0d",
             cpu_exc[47:32], cpu_exc[31:0], cpu_mmuf[31:0], cpu_mmuf[51] ? "read" : "write", cpu_mmuf[50:48],
             cpu_mmuf[52], cpu_mmuf[47:32], cpu_mmuf[53], cpu_mmuf[54]);

  // --------------------------------------------------------------- GLUE
  wire        ram_req, ram_we, ram_refresh, rom_req;
  wire [24:0] ram_addr;
  wire  [3:0] ram_be;
  wire [31:0] ram_wdata;
  wire [15:0] rom_addr;
  reg  [31:0] ram_rdata = 0;
  reg         ram_ack = 0;
  wire        via1_sel, via2_sel, scc_sel, scsi_sel, scsi_dack, asc_sel, swim_sel, exp_sel;
  wire        dev_strobe, dev_rw, e_clk, c3m_en, slot_sel, slot_irq_or_n;
  wire [12:0] dev_addr;
  wire  [7:0] dev_wdata;
  reg         hsync_n = 1;
  reg         irq1_n = 1;             // VIA1's IRQ, raised by the bench (B3; below)
  reg         irq2_n = 1;             // VIA2's IRQ (level 2), raised by the bench's nested mode (KNOWN ISSUES 28)
  wire        fpu_sel;
  wire  [1:0] fpu_dsack_n;
  wire [31:0] fpu_rdata, fpu_q;

  se30_glue glue (
    .clk(clk), .c16_en(phi1), .reset_n(reset_n),
    .cpu_addr(cpu_addr), .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n), .cpu_rw_n(cpu_rw_n), .cpu_fc(cpu_fc),
    .cpu_siz(cpu_siz), .cpu_dout(cpu_dout), .cpu_din(cpu_din),
    .dsack_n(dsack_n), .berr(glue_berr), .ipl_n(ipl_n),
    .ram_req(ram_req), .ram_we(ram_we), .ram_addr(ram_addr), .ram_be(ram_be), .ram_wdata(ram_wdata),
    .ram_rdata(ram_rdata), .ram_ack(ram_ack), .ram_refresh(ram_refresh),
    .rom_req(rom_req), .rom_addr(rom_addr), .rom_rdata(32'h0), .rom_ack(1'b0),
    .via1_sel(via1_sel), .via2_sel(via2_sel), .scc_sel(scc_sel), .scsi_sel(scsi_sel), .scsi_dack(scsi_dack),
    .asc_sel(asc_sel), .swim_sel(swim_sel), .exp_sel(exp_sel), .dev_strobe(dev_strobe), .dev_addr(dev_addr),
    .dev_rw(dev_rw), .dev_wdata(dev_wdata), .dev_rdata(8'h00), .scsi_drq(1'b0),
    .e_clk(e_clk), .c3m_en(c3m_en),
    .fpu_sel(fpu_sel), .fpu_dsack_n(fpu_dsack_n), .fpu_rdata(fpu_rdata),
    .slot_sel(slot_sel), .slot_dsack0_n(1'b1), .slot_rdata(8'h00),
    .via1_irq_n(irq1_n), .via2_irq_n(irq2_n), .scc_irq_n(1'b1), .nmi_n(1'b1),
    .slot_irq_n(6'b111111), .slot_irq_or_n(slot_irq_or_n),
    .overlay(1'b0), .ramsiz(2'b01), .hsync_n(hsync_n));

  // ---------------------------------------------------------------- FPU
  se30_fpu #(
    .UROM_HEX("../../rtl/fpu/ucode/ucode.urom.hex"), .NROM_HEX("../../rtl/fpu/ucode/ucode.nrom.hex"),
    .ENTRY_HEX("../../rtl/fpu/ucode/ucode.entry.hex"), .KROM_HEX("../../rtl/fpu/ucode/ucode.krom.hex"),
    .NSEL_HEX("../../rtl/fpu/ucode/ucode.nsel.hex"),
    .CVT_HEX("../../rtl/fpu/ucode/ucode.cvt.hex"), .CVSEL_HEX("../../rtl/fpu/ucode/ucode.cvsel.hex"), .TADJ_HEX("../../rtl/fpu/ucode/ucode.tadj.hex")
  ) fpu (
    .clk(clk), .fast(1'b0), .ce(phi1), .reset(!(reset_n && reset_out_n)),
    .cs(fpu_sel), .rw(cpu_rw_n), .a(cpu_addr[4:0]), .din(cpu_dout), .dout(fpu_q),
    .dsack_n(fpu_dsack_n), .dbg_exop(), .dbg_clocks(), .dbg_err(), .dbg_state());

  // Interrupts inside a dialog (B3, inject.txt's second number = 1): VIA1's
  // IRQ (level 1) rises when the first come-again ($8900) is read from the
  // response CIR and when the next not-ready ($01xx) is read from the save
  // CIR, and falls when the handler writes $3F00.  A second number above 1
  // (B5) is an instruction's address: the IRQ rises at the first released-
  // while-running null ($0900) or come-again ($8900) that instruction reads.
  reg [31:0] irq_mode = 0;
  reg [31:0] cps_want = 32'hFFFFFFFF;       // inject.txt's third number: CPU-space cycles to other IDs (B5)
  // inject.txt's fourth to eleventh numbers (B5c): addresses whose first
  // access - data or program space - ends in a bus error, once each (0: none)
  reg [31:0] ba [0:7];
  reg  [7:0] ba_used = 0;
  integer bi;
  initial for (bi = 0; bi < 8; bi = bi + 1) ba[bi] = 0;
  // a write the bench faults must not be posted (plan 1.17.7): the buffer
  // acknowledges a RAM write early and could report its fault only late -
  // the SE/30's RAM never bus-errors, this bench's injection does - so a
  // run with any injected write fault (b5c) waits for every write
  assign post_en = !((ba[0] != 0 && !ba[0][0]) || (ba[1] != 0 && !ba[1][0]) || (ba[2] != 0 && !ba[2][0]) || (ba[3] != 0 && !ba[3][0]) ||
                     (ba[4] != 0 && !ba[4][0]) || (ba[5] != 0 && !ba[5][0]) || (ba[6] != 0 && !ba[6][0]) || (ba[7] != 0 && !ba[7][0]));
  always @(posedge clk) begin
    if (!cpu_as_n && cpu_fc != 3'd7)
      for (bi = 0; bi < 8; bi = bi + 1)
        if (ba[bi] != 0 && !ba_used[bi] && cpu_addr == {ba[bi][31:1], 1'b0} && (!ba[bi][0] || cpu_rw_n)) begin
          berr_inj <= 1; ba_used[bi] <= 1;                  // (bit 0 set: a read only)
        end
    if (cpu_as_n) berr_inj <= 0;
  end
  integer nirq = 0;
  reg dlg_seen = 0; reg [31:0] dlg_pc = 0; integer dlg_n = 0, ndlg = 0, irq_skip = 0;   // (mode $FFFFFFFB)
  initial if ($value$plusargs("IRQSKIP=%d", irq_skip)) ;
  reg nest_done = 0;
  reg arm_done = 1;                    // 0 while the arming routine runs (gen_program.py ARM)
  always @(posedge clk) begin
    if (irq1_n && arm_done && fpu_sel && cpu_rw_n && fpu_dsack_n != 2'b11 &&
        (((irq_mode == 1 || irq_mode == 32'hFFFFFFFD) && nirq == 0 && cpu_addr[4:0] == 5'd0 && fpu_q[31:16] == 16'h8900) ||
         (irq_mode == 32'hFFFFFFFC && nirq == 0 && cpu_addr[4:0] == 5'd4 && fpu_q[31:24] == 8'h01) ||
         (irq_mode == 1 && nirq == 1 && cpu_addr[4:0] == 5'd4 && fpu_q[31:24] == 8'h01) ||
         (irq_mode > 1 && nirq == 0 && cpu_addr[4:0] == 5'd0 && fpu_q[30:16] == 15'h0900 &&
          cpu.kernel.opcode_pc == irq_mode))) begin
      irq1_n <= 0; nirq = nirq + 1;
    end
    if (phi1 && ram_req && !ram_ack && ram_we && ram_addr[14:0] == (32'h3F00 >> 2)) irq1_n <= 1;
    // nested (KNOWN ISSUES 28, inject.txt's second number = $FFFFFFFD, or $FFFFFFFC
    // for level 1 at the first FSAVE not-ready instead): level 1 at
    // the first come-again as mode 1, and level 2 raised at level 1's IACK, so
    // it is pending at the level-1 handler's first instruction; the program's
    // write to $3F0C drops it
    if ((irq_mode == 32'hFFFFFFFD || irq_mode == 32'hFFFFFFFC) && !nest_done && !cpu_as_n && cpu_fc == 3'd7 &&
        cpu_addr[31:4] == 28'hFFFFFFF && cpu_addr[3:1] == 3'd1) begin
      irq2_n <= 0; nest_done <= 1;
    end
    if (phi1 && ram_req && !ram_ack && ram_we && ram_addr[14:0] == (32'h3F0C >> 2)) irq2_n <= 1;
    // the arming interrupt (gen_program.py ARM, regression gap 1): a write to $3F60 raises level 2
    // and holds the program's own interrupt triggers (arm_done) until the routine's write to $3F64
    if (phi1 && ram_req && !ram_ack && ram_we && ram_addr[14:0] == (32'h3F60 >> 2)) begin irq2_n <= 0; arm_done <= 0; end
    if (phi1 && ram_req && !ram_ack && ram_we && ram_addr[14:0] == (32'h3F64 >> 2)) arm_done <= 1;
  end

  // A coprocessor that answers what the 68882 never does (B3): the first
  // response CIR read of the instruction at inject.txt's address (0: none)
  // reads the reserved primitive $0B00, once - the MPU's protocol violation.
  reg [31:0] inj_pc = 0;
  reg inj_armed = 1, inj_q = 0;
  wire inj_hit = inj_armed && inj_pc != 0 && fpu_sel && cpu_rw_n && cpu_addr[4:0] == 5'd0 &&
                 cpu.kernel.opcode_pc == inj_pc;
  always @(posedge clk) begin
    if (inj_hit) inj_q <= 1;
    if (inj_q && cpu_as_n) begin inj_armed <= 0; inj_q <= 0; end
  end
  assign fpu_rdata = inj_hit ? {16'h0B00, fpu_q[15:0]} : fpu_q;
  integer fdi;
  initial begin
    fdi = $fopen("inject.txt", "r");
    if (fdi) begin if ($fscanf(fdi, "%h %h %h %h %h %h %h %h %h %h %h", inj_pc, irq_mode, cps_want,
                            ba[0], ba[1], ba[2], ba[3], ba[4], ba[5], ba[6], ba[7])) ; $fclose(fdi); end
  end

  // HSYNC* as the video PALs make it (only the UI6 timeout cares)
  integer px = 0;
  always @(posedge clk) if (phi1) begin
    px <= (px == 703) ? 0 : px + 1;
    hsync_n <= !((px + 1 >= 535) || (px + 1 < 119));
  end

  // ---------------------------------------------------------- RAM model
  reg [15:0] img [0:65535];
  reg [31:0] ram [0:32767];
  integer i;
  always @(posedge clk) if (phi1) begin
    ram_ack <= 0;
    if (ram_req && !ram_ack) begin
      if (ram_we) begin
        if (ram_be[3]) ram[ram_addr[14:0]][31:24] <= ram_wdata[31:24];
        if (ram_be[2]) ram[ram_addr[14:0]][23:16] <= ram_wdata[23:16];
        if (ram_be[1]) ram[ram_addr[14:0]][15:8]  <= ram_wdata[15:8];
        if (ram_be[0]) ram[ram_addr[14:0]][7:0]   <= ram_wdata[7:0];
      end
      ram_rdata <= ram[ram_addr[14:0]];
      ram_ack <= 1;
    end
  end

  // Random interrupts (KNOWN ISSUES 28, inject.txt's second number = $FFFFFFFE):
  // while the program's $3F04 is set and its $3F08 clear, the IRQ rises again
  // a pseudo-random 30-1053 clocks after the handler dropped it; and a user-
  // code instruction ($1800-$1FFF) decoded in supervisor mode is a failure.
  reg [31:0] lfsr = 32'h1234_5679;
  initial if ($value$plusargs("IRQSEED=%h", lfsr)) $display("---- +IRQSEED=%08x", lfsr);   // (KNOWN ISSUES 38: b3x's seeds)
  integer rdelay = 100, sviol = 0;
  reg [31:0] lfsr2 = 32'h0BAD_F00D;
  integer rdelay2 = 777, nirq2 = 0;
  always @(posedge clk) begin
    if (irq_mode == 32'hFFFFFFFE && irq1_n && ram[32'h3F04 >> 2] != 0 && ram[32'h3F08 >> 2] == 0) begin
      if (rdelay == 0) begin
        irq1_n <= 0; nirq = nirq + 1;
        lfsr = {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
        rdelay = 30 + (lfsr & 1023);
      end else rdelay = rdelay - 1;
    end
    // KNOWN ISSUES 38 (inject.txt's second number = $FFFFFFFB, b3x's B3X_DLG=1):
    // while the program's $3F04 is set and its $3F08 clear, level 1 at the
    // +IRQSKIP-th come-again ($8900, $C900) a user instruction ($1800-$1FFF, fif $C000-$DFFF, frs $12000-$15FFF)
    // reads - counted per instruction instance, so the RTE's re-read is not
    // taken again: every suspended dialog gets one context switch
    if (irq_mode == 32'hFFFFFFFB && fpu_sel && cpu_rw_n && fpu_dsack_n != 2'b11 && !dlg_seen &&
        cpu_addr[4:0] == 5'd0 && (fpu_q[31:16] == 16'h8900 || fpu_q[31:16] == 16'hC900) &&
        ((cpu.kernel.opcode_pc >= 32'h1800 && cpu.kernel.opcode_pc < 32'h2000) || (cpu.kernel.opcode_pc >= 32'hC000 && cpu.kernel.opcode_pc < 32'hE000) ||
         (cpu.kernel.opcode_pc >= 32'h12000 && cpu.kernel.opcode_pc < 32'h16000)) &&
        ram[32'h3F04 >> 2] != 0 && ram[32'h3F08 >> 2] == 0) begin
      dlg_seen <= 1;
      if (cpu.kernel.opcode_pc != dlg_pc) begin dlg_pc <= cpu.kernel.opcode_pc; dlg_n = 0; end
      if ((cpu.kernel.opcode_pc != dlg_pc ? 0 : dlg_n) == irq_skip && irq1_n) begin irq1_n <= 0; nirq = nirq + 1; ndlg = ndlg + 1; end
      dlg_n = (cpu.kernel.opcode_pc != dlg_pc ? 0 : dlg_n) + 1;
    end
    if (!fpu_sel) dlg_seen <= 0;
    // and level 2 (VIA2) on its own random delay, 200-4295 clocks, dropped by $3F0C
    if (irq_mode == 32'hFFFFFFFE && irq2_n && ram[32'h3F04 >> 2] != 0 && ram[32'h3F08 >> 2] == 0) begin
      if (rdelay2 == 0) begin
        irq2_n <= 0; nirq2 = nirq2 + 1;
        lfsr2 = {lfsr2[30:0], lfsr2[31] ^ lfsr2[21] ^ lfsr2[1] ^ lfsr2[0]};
        rdelay2 = 200 + (lfsr2 & 4095);
      end else rdelay2 = rdelay2 - 1;
    end
    if ((irq_mode == 32'hFFFFFFFE || irq_mode == 32'hFFFFFFFB) && cpu.kernel.clkena_lw && cpu.kernel.decodeOPC &&
        ((cpu.kernel.opcode_pc >= 32'h1800 && cpu.kernel.opcode_pc < 32'h2000) || (cpu.kernel.opcode_pc >= 32'hC000 && cpu.kernel.opcode_pc < 32'hE000) ||
         (cpu.kernel.opcode_pc >= 32'h12000 && cpu.kernel.opcode_pc < 32'h16000)) && cpu.kernel.FlagsSR[5]) begin
      if (sviol < 5) $display("FAIL: user code at %08x decoded in supervisor mode (t=%0t, IRQ %0d)", cpu.kernel.opcode_pc, $time, nirq);
      sviol = sviol + 1;
    end
  end

  // --------------------------------------------- the coprocessor cycles
  integer cir_cycles = 0, cpu_space_other = 0;
  reg as_q = 1;
  always @(posedge clk) if (phi1) begin
    if (!cpu_as_n && as_q && cpu_fc == 3'd7) begin
      if (cpu_addr[19:13] == 7'b0010_001) cir_cycles = cir_cycles + 1;
      else cpu_space_other = cpu_space_other + 1;
    end
    as_q = cpu_as_n;
  end

  // ftime (FUTURE ADDITIONS 13): at each write to $3F80, its value and the
  // 68030 clocks (phi1) so far, the CIR cycles, the clocks with AS* low on
  // them, the response CIR reads and those that read come-again (CA set)
  integer t_clk = 0, t_circlk = 0, t_resp = 0, t_ca = 0, t_last = -10;
  reg t_got = 0;
  always @(posedge clk) if (phi1) begin
    t_clk = t_clk + 1;
    if (cpu_as_n) t_got = 0;
    if (!cpu_as_n && cpu_fc == 3'd7 && cpu_addr[19:13] == 7'b0010_001) t_circlk = t_circlk + 1;
    if (!cpu_as_n && !t_got && cpu_fc == 3'd7 && cpu_addr[19:13] == 7'b0010_001 && cpu_addr[4:0] == 5'd0 && cpu_rw_n &&
        fpu_dsack_n != 2'b11) begin
      t_got = 1; t_resp = t_resp + 1;
      if (fpu_q[31]) t_ca = t_ca + 1;
    end
    if (ram_req && !ram_ack && ram_we && ram_addr[14:0] == (32'h3F80 >> 2) && t_clk - t_last > 4) begin
      t_last = t_clk;
      $display("TMARK %0d clk %0d cir %0d circlk %0d resp %0d ca %0d", ram_wdata, t_clk, cir_cycles, t_circlk, t_resp, t_ca);
    end
  end

  // Class 12 (fsx): each access the instruction makes before the faulted one
  // goes out ONCE. The program's table at $3E00 (magic $0CE00CE0, or $0CE00CE1
  // to fail on a mismatch - KNOWN ISSUES 56, FSX_ONCE=1): the
  // reference run's windows [lo,hi) at $3E04/$3E0C, the faulting run's at
  // $3E14/$3E1C/$3E24, each run ending at its first write to $3E2C / $3E30.
  // The bus cycles (not CPU space) to each run's windows must match.
  integer once_n0 = 0, once_n1 = 0, once_c0 = 0, once_c1 = 0, once_ph = 0;
  function in_w(input [31:0] x, input [31:0] t);
    in_w = x >= ram[t >> 2] && x < ram[(t >> 2) + 1];
  endfunction
  reg as_q2 = 1;
  always @(posedge clk) if (phi1) begin
    if (ram[32'h3E00 >> 2][31:1] == 31'h06700670 && !cpu_as_n && as_q2) begin
      if (cpu_fc == 3'd7) begin
        if (cpu_addr[19:13] == 7'b0010_001) begin
          if (once_ph == 0) once_c0 = once_c0 + 1; else if (once_ph == 1) once_c1 = once_c1 + 1;
        end
      end else begin
        if (once_ph == 0 && (in_w(cpu_addr, 32'h3E04) || in_w(cpu_addr, 32'h3E0C))) once_n0 = once_n0 + 1;
        if (once_ph == 1 && (in_w(cpu_addr, 32'h3E14) || in_w(cpu_addr, 32'h3E1C) || in_w(cpu_addr, 32'h3E24))) once_n1 = once_n1 + 1;
        if (!cpu_rw_n && once_ph == 0 && cpu_addr == ram[32'h3E2C >> 2]) once_ph = 1;
        else if (!cpu_rw_n && once_ph == 1 && cpu_addr == ram[32'h3E30 >> 2]) once_ph = 2;
      end
    end
    as_q2 = cpu_as_n;
  end

  // +trace: every bus cycle as it ends (address, FC, R/W, SIZ, data, DSACK/BERR)
  reg trace_on = 0;
  integer ntr = 0, ntrmax = 400;          // +ntr=N: trace N bus cycles (default 400)
  initial begin trace_on = $test$plusargs("trace"); if ($value$plusargs("ntr=%d", ntrmax)) ; end
  // +trace: the kernel's micro-state as it changes, with the opcode
  integer trms = -1;
  always @(posedge clk) if (trace_on && cpu.kernel.clkena_lw && ntr < ntrmax &&
                            (cpu.kernel.micro_state != trms || cpu.kernel.decodeOPC)) begin
    trms = cpu.kernel.micro_state;
    $display("t=%0t     ustate=%0d next=%0d opcode=%04x brief=%04x state=%b setstate=%b decodeOPC=%b PC=%08x flv=%b", $time,
             cpu.kernel.micro_state, cpu.kernel.next_micro_state, cpu.kernel.opcode, cpu.kernel.brief,
             cpu.kernel.state, cpu.kernel.setstate, cpu.kernel.decodeOPC, cpu.kernel.TG68_PC, cpu.kernel.fline_context_valid);
  end
  reg tr_as_q = 1;
  always @(posedge clk) if (trace_on && phi1) begin
    if (!cpu_as_n && tr_as_q && ntr < ntrmax)
      $display("t=%0t   start %s %08x fc=%0d siz=%0d  ustate=%0d", $time, cpu_rw_n ? "R" : "W", cpu_addr, cpu_fc, cpu_siz,
               cpu.kernel.micro_state);
    tr_as_q = cpu_as_n;
  end
  always @(posedge clk) if (trace_on && phi1 && !cpu_as_n && (dsack_n != 2'b11 || berr) && ntr < ntrmax) begin
    ntr = ntr + 1;
    $display("t=%0t %s %08x fc=%0d siz=%0d %s=%08x dsack=%b berr=%b", $time,
             cpu_rw_n ? "R" : "W", cpu_addr, cpu_fc, cpu_siz, cpu_rw_n ? "din" : "dout",
             cpu_rw_n ? cpu_din : cpu_dout, dsack_n, berr);
  end

  // The user-mode checks (2026-10-21, the FPU sweep gap's item 1 - the
  // integer sweeps' MODECHK and +UOK for fsw and fif): ucheck.hex, written by
  // gen_program.py for every program, holds 16 user-code ranges then 32
  // user-data ranges as {lo, hi} pairs (all zero: the checks off).  A user-code
  // instruction decoded in supervisor mode, or a user-FC (1, 2) bus beat outside
  // every range, is a failure - a fault's resume landing in the wrong mode or
  // reading or writing where the program never named.
  reg  [31:0] uck [0:95];
  reg         uck_en = 0;
  integer     uck_sv = 0, uck_stray = 0, uj;
  initial begin
    $readmemh("ucheck.hex", uck);
    uck_en = (uck[0] != 0 || uck[1] != 0);
  end
  function uck_code(input [31:0] x);
    begin
      uck_code = 0;
      for (uj = 0; uj < 16; uj = uj + 1) if (uck[2*uj+1] != 0 && x >= uck[2*uj] && x < uck[2*uj+1]) uck_code = 1;
    end
  endfunction
  function uck_any(input [31:0] x);
    begin
      uck_any = uck_code(x);
      for (uj = 16; uj < 48; uj = uj + 1) if (uck[2*uj+1] != 0 && x >= uck[2*uj] && x < uck[2*uj+1]) uck_any = 1;
    end
  endfunction
  always @(posedge clk) if (uck_en && reset_n) begin
    if (cpu.kernel.clkena_lw && cpu.kernel.decodeOPC && cpu.kernel.FlagsSR[5] && uck_code(cpu.kernel.opcode_pc)) begin
      if (uck_sv < 5) $display("FAIL: user code at %08x decoded in supervisor mode (t=%0t)", cpu.kernel.opcode_pc, $time);
      uck_sv = uck_sv + 1;
    end
    if (phi1 && !cpu_as_n && (dsack_n != 2'b11) && (cpu_fc == 3'd1 || cpu_fc == 3'd2) && !uck_any(cpu_addr)) begin
      if (uck_stray < 8) $display("FAIL: a user %s at %08x the program never named (FC %0d, t=%0t)", cpu_rw_n ? "read" : "write", cpu_addr, cpu_fc, $time);
      uck_stray = uck_stray + 1;
    end
  end

  // ------------------------------------------------------------ the run
  // class 4b (PROG=fswi, +IRQLOOP): a level-1 interrupt at offsets.txt's
  // offset i-1 after iteration i's marker ($3F90 written), i > 0
  integer maxclk, il_on = 0, il_n = 0, il_at = -1, il_cyc = 0, il_fd, il_r, il_t0 = 0, il_it = -1, il_s = 0, il_e = 0;
  integer il_off [0:4095];
  initial if ($test$plusargs("IRQLOOP")) begin
    il_on = 1;
    il_fd = $fopen("offsets.txt", "r");
    while (!$feof(il_fd) && il_n < 4096) begin il_r = $fscanf(il_fd, "%d", il_off[il_n]); if (il_r == 1) il_n = il_n + 1; end
    $fclose(il_fd);
    $display("---- +IRQLOOP: %0d offsets", il_n);
  end
  always @(posedge clk) begin
    il_cyc <= il_cyc + 1;
    if (il_on && phi1 && ram_req && !ram_ack && ram_we && ram_addr[14:0] == (32'h3F90 >> 2)) begin
      il_at <= (ram_wdata >= 1 && ram_wdata - 1 < il_n) ? il_cyc + il_off[ram_wdata - 1] : -1;
      if (ram_wdata == 1) $display("---- +IRQLOOP: an iteration is %0d clocks", il_cyc - il_t0);
      il_t0 = il_cyc; il_it = ram_wdata;
    end
    // +IRQLOOP's events: iteration 0's instruction decoded, and the next
    if (il_on && il_it == 0 && cpu.kernel.clkena_lw && cpu.kernel.decodeOPC) begin
      if (cpu.kernel.opcode_pc == ram[32'h3F1C >> 2] && !il_s) begin il_s = 1; $display("EVT insn %0d", il_cyc - il_t0); end
      if (cpu.kernel.opcode_pc == ram[32'h3F20 >> 2] && il_s && !il_e) begin il_e = 1; $display("EVT end %0d", il_cyc - il_t0); end
    end
    if (il_on && il_it == 0 && il_s && !il_e && phi1 && ram_req && !ram_ack && ram_we && ram_addr[14:0] == (32'h3010 >> 2))
      $display("EVT pf %0d", il_cyc - il_t0);   // the pager's count: its RTE is near
    else if (il_on && il_at >= 0 && il_cyc >= il_at) begin irq1_n <= 0; nirq = nirq + 1; il_at <= -1; end
  end
  integer pass = 0, fails = 0, n, fd, r;
  reg [31:0] a, want, mask, v;
  initial begin
    $readmemh("program.hex", img);
    for (i = 0; i < 32768; i = i + 1) ram[i] = {img[2*i], img[2*i+1]};
    repeat (20) @(posedge clk);
    reset_n = 1;
    n = 0;
    if (!$value$plusargs("MAXCLK=%d", maxclk)) maxclk = 2000000;
    while (ram[32'h3FF0 >> 2] == 32'h0 && !halted && n < maxclk) begin @(posedge clk); n = n + 1; end
    repeat (200) @(posedge clk);
    v = ram[32'h3FF0 >> 2];
    $display("---- the run: %0d clocks, marker %08x, %0d CIR cycles, %0d other CPU-space cycles",
             n, v, cir_cycles, cpu_space_other);
    if (ram[32'h3E40 >> 2] == 32'h48414C54) begin   // 'HALT': the program expects a double bus fault (c10)
      if (halted) begin pass = pass + 1; $display("---- the CPU halted, as expected (double bus fault)"); end
      else begin fails = fails + 1; $display("FAIL: the CPU did not halt (a double bus fault expected)"); end
    end
    else if (ram[32'h3E40 >> 2] == 32'h414E5945)    // 'ANYE': a known deviation (c10, KNOWN ISSUES 57) - reported only
      $display("NOTE: the run ended %0s (KNOWN ISSUES 57; C10_STRICT=1 checks it to the UM)", halted ? "halted" : "with a bus error");
    else if (halted) begin fails = fails + 1; $display("FAIL: the CPU halted (double bus fault)"); end
    if (v[31:16] == 16'hDEAD) begin
      fails = fails + 1;
      $display("FAIL: exception vector %0d taken (%0s)", v[7:0], v[7:0] == 8'd11 ? "the F-line" : "unexpected");
    end
    if (uck_en) begin
      $display("---- user-mode checks: %0d user-code decodes in supervisor mode, %0d user beats outside the named ranges", uck_sv, uck_stray);
      if (uck_sv == 0 && uck_stray == 0) pass = pass + 1;
      else fails = fails + 1;
    end
    if (cps_want != 32'hFFFFFFFF) begin
      if (cpu_space_other == cps_want) pass = pass + 1;
      else begin fails = fails + 1; $display("FAIL: %0d other CPU-space cycles, expected %0d", cpu_space_other, cps_want); end
    end
    if (irq_mode == 32'hFFFFFFFE || irq_mode == 32'hFFFFFFFB) begin
      if (irq_mode == 32'hFFFFFFFE) $display("---- random IRQs: %0d level 1, %0d level 2", nirq, nirq2);
      else $display("---- dialog IRQs (come-again %0d): %0d", irq_skip, ndlg);
      if (sviol == 0) pass = pass + 1;
      else begin fails = fails + 1; $display("FAIL: %0d user-code instructions decoded in supervisor mode", sviol); end
    end
    if (ram[32'h3E00 >> 2][31:1] == 31'h06700670) begin
      $display("---- class 12: the operand's bus cycles %0d (reference) / %0d (faulting), CIR cycles %0d / %0d",
               once_n0, once_n1, once_c0, once_c1);
      if (once_ph == 2 && once_n0 > 0 && once_n1 == once_n0) pass = pass + 1;
      else if (!ram[32'h3E00 >> 2][0]) $display("NOTE: the faulting run's operand took %0d bus cycles, the reference %0d (KNOWN ISSUES 56; FSX_ONCE=1 checks it)", once_n1, once_n0);
      else begin fails = fails + 1; $display("FAIL: the faulting run's operand took %0d bus cycles, the reference %0d (an access went out again)", once_n1, once_n0); end
    end
    if (cir_cycles > 0) pass = pass + 1;
    else begin fails = fails + 1; $display("FAIL: no coprocessor cycle"); end
    fd = $fopen("expect.txt", "r");
    while (!$feof(fd)) begin
      r = $fscanf(fd, "%h %h %h\n", a, want, mask);
      if (r == 3) begin
        v = ram[a >> 2];
        if ((v & mask) === (want & mask)) pass = pass + 1;
        else begin fails = fails + 1; $display("FAIL $%04x: %08x, expected %08x (mask %08x)", a, v, want, mask); end
      end
    end
    $fclose(fd);
    if (fails == 0) $display("==== PASS: %0d checks - the 68030 and the 68882 run the program's dialogs", pass);
    else $display("==== FAIL: %0d failures, %0d passes", fails, pass);
    $finish;
  end

endmodule
