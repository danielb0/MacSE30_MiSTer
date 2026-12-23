# The SE/30 core's 68030: changes to the TG68K kernel, the PMMU, and a new 68882

Daniel Baum, 2026-10-24, updated 2026-11-11 (fixes 37-46, the known-open list, how it was tested) and 2026-11-24
(fixes 47-48). The CPU of the Macintosh SE/30, IIcx and IIci MiSTer cores, measured against where it came from:

| file | baseline |
|---|---|
| `TG68KdotC_Kernel.vhd`, `TG68K_ALU.vhd`, `TG68K_Pack.vhd`, `TG68K_PMMU_030.vhd` | apolkosnik/Minimig-AGA_MiSTer, branch `030_mmu2`, commit `c3e8a0d` (2026-07-25) |
| `TG68K_ALU.vhd` | plus one hunk from danifunker/MacIIvi_MiSTer `498eb34`: the DIVU divide-by-zero CCR correction |

Everything was built to Motorola's documentation (the MC68030 User's Manual, 3rd edition;
the MC68881/MC68882 User's Manual; the M68000 Family Programmer's Reference Manual). MAME and
WinUAE were cross-checks, never the specification. Commit hashes refer to the SE/30 project's
development history.

## New hardware

- **The 68030's 32-bit bus.** The kernel's beat engine moves n bytes a beat, sizes the port
  dynamically from DSACK (UM Table 7-1), places the bytes on the lanes the address names
  (Tables 7-4, 7-7), and prefetches the aligned long with a holding register. A 16-bit shape
  remains for 16-bit hosts (`DATA_WIDTH` generic).
- **The instruction and data caches** (UM section 6; new - upstream's `TG68K_Cache_030.vhd` is
  not used): 16 lines of four longs each, entry by entry, logically tagged with the function
  code, the data cache write-through with write-allocate; CACR's enable, freeze and clear bits
  and CAAR; CDIS*. Burst fills (UM 6.1.3.2, 7.3.7) on the IIci core only (the SE/30 and IIcx
  never run bursts).
- **The coprocessor interface** (UM section 10): cpGEN, cpScc, cpDBcc, cpTRAPcc, cpBcc,
  cpSAVE and cpRESTORE, with every operand transfer and EA mode including the full extension
  format, the mid-instruction frame `$9`, and a bus error or page fault at any beat of a dialog,
  stacked in a long `$B` frame and resumed at that beat by RTE (UM 10.5.2.8).
- **A 68882** (new, `rtl/fpu`): the BIU, CU and a microcoded APU with a 67-bit datapath, written
  from the 68882 manual; the CU's concurrent FMOVEs and instruction queue; FSAVE/FRESTORE
  frames; checked against WinUAE's cputest 6888x corpus. Execution times follow the manual's
  Table 8-3.
- **Same-clock ATC hits:** a clean ATC hit answers in the clock the logical address appears,
  with four copies of the entries compared at the TC page size.
- **Optional, SE/30-specific:** a write pending buffer, and a pace that holds each instruction
  to the UM's section 11 times (so software timing loops run at the real machine's speed).

## Bug fixes (48)

### Bus and bus errors

1. MOVEM on the 32-bit port put the next register 2 bytes on (the ALU's 16-bit constants).
2. An external bus error on a data read resumed one word into the next instruction; it now
   restarts the instruction with DF set, as a PMMU data fault does (UM 8.2).
3. An external bus error on a write took the wrong path; it restarts with the instruction's
   PC in the frame (UM Table 8-6).
4. A bus error completed in software (the handler fixes the access, clears DF, RTE) was run
   again.
5. PMOVE of CRP/SRP from memory read its low long at EA + 2 on the 32-bit port.
6. CMPM.L and ADDX.L -(Ay),-(Ax) lost the first operand's upper word when the long came in
   one 32-bit beat.
7. CHK2/CMP2's step to the upper bound used the 16-bit-bus constant.
8. CLR, Scc and MOVE from SR/CCR read their memory destination (the 68000 does; the 68030's
   timing tables list no read).
9. The PMMU walker could start a cycle on a stale request after an acknowledge (wrapper).
10. A write to an invalid page reached memory before its fault dispatched (wrapper).
11. The Minimig's shared-memory window (`$00DD4000-$00DD5FFF`) bypassed the PMMU: with
    translation on, accesses there took the PMMU's last physical address. Removed for the
    Macintosh, where it is RAM. **An Amiga core needs it**; it should become a generic option.

### Exceptions, stack frames and RTE

12. A user-mode RTR popped its CCR and PC with the supervisor function code (every Unix signal
    return failed).
13. Format `$A`: the continuation PC after a write fault counted a brief-format d8(An,Xn) one
    word long.
14. Format `$A`: a split operand's later beat stacked the operand's size, not the faulted
    cycle's (UM 8.2.2: the bytes still to go, the DOB right-justified).
15. A data beat the PMMU faulted did not end its operand; the next beat ran and was stacked.
16. JSR and BSR were resumed from a short frame after their push faulted, skipping the
    subroutine; they now take the long frame and re-run.
17. A bit field's first write took the short frame; its fifth byte's SIZE was wrong.
18. A bit field's last write is replayed alone; CAS, CAS2 and TAS fault on a write-protected
    page at their read (UM 9.5.3.1).
19. An RTE back into a coprocessor dialog skipped the deferred supervisor-to-user A7 swap.
20. An exception before a handler's first instruction re-stacked the coprocessor's frame
    instead of a format `$0` at the handler.

### Instruction restart after page faults

21. A fetch fault on an instruction's own extension words was dropped when decode was idle;
    the instruction then consumed garbage. It now restarts when the word is used (UM 8.1.2).
22. A page-faulted write after a full-format EA resumed one word late.
23. Instruction-fetch page faults resumed at the wrong place for 11 instruction shapes.
24. The restart's CCR snapshot rolled back past the previous instruction's flag write.
25. A fetch-faulted instruction drained with its bus cycles live: reads, writes and jumps at
    addresses built from garbage words.
26. A restart's second rollback kept a faulted instruction's late write of A7.
27. A long branch's second displacement word was not a consumer of its fetch.
28. A DIVU/DIVS whose operand faulted took a zero-divide trap from the garbage and returned to
    user code in supervisor mode.
29. An FPU instruction's immediate long whose second word page-faulted resumed by fetching the
    first word again.
30. An F-line instruction whose second word's fetch faulted hung the CPU (cpGEN and PMOVE
    decode).

### MOVES and the PMMU

31. MOVES Rn,(d16,An) / (xxx) whose write page-faulted resumed one word early.
32. A (xxx).L or (d16,An) MOVES after an (An)-form one took its address from the base
    register.
33. MOVES.L An,(An)+ / -(An) stored the old An in the long's first beat (PRM: the updated one).
34. The PMMU's EA path's own extension-word fetches armed no restart (a faulted d16 stored TC
    at the wrong address).
35. PMOVE's FD came from a register a clock or more stale: a PMOVE read just before
    PMOVE (An),CRP loaded the root pointer without flushing the ATC, and the next process ran
    on the previous one's translations.
36. The coprocessor's EA lacked the full extension format (an F-line on `FMOVE ([bd],od)`).

### Since 2026-10-24: bus errors with interrupts, completion and trace

37. An external bus error on a data read was lost when an interrupt arrived during the cycle:
    the read completed with the bus's junk, the interrupt was taken, and the bus error surfaced
    at the handler's first instruction with the mask left raised. The bus error now wins on the
    edge it arrives (group 0 before group 1, UM 8.1). Found on the board: the game The Pawn
    (1986) reads an empty slot with interrupts open.
38. The same read's frame stacked condition codes computed from the junk operand; the CCR is
    now restored to its value before the instruction (UM 8.2.2).
39. A handler that completes a faulted access (DF cleared, UM 8.2.1) hung any instruction
    whose later access also faulted (MOVEM, a read-modify-write): the kernel re-executes the
    instruction, so its earlier accesses went out again and faulted again. Each data operand
    now has an ordinal within its instruction; reads are logged, and the re-execution takes
    the operands before the fault from the log, the faulted one from the DIB (sign-extended),
    and runs only the later ones on the bus.
40. CAS, CAS2 and TAS (locked cycles, RM set) took a bus error with the prefetch pointer in the
    frame, resumed past the instruction under a rerun handler, and kept junk in CAS's compare
    register. They now restart with the instruction's PC and their registers rolled back; an
    RTE of an RM=1, DF=0 frame resumes after the instruction (the handler emulated it, UM
    8.2.2), CAS2's six bytes counted.
41. A handler that completes a split operand's later cycle (a long across a bus-error
    boundary, a bit field's fifth byte) lost the bytes the first cycle had read; the DIB holds
    only the bytes remaining, right-justified (UM 8.2.2), and they are now joined.
42. PACK and UNPK -(Ax),-(Ay) read their destination before writing it (the timing table's
    11(1/0/1): one read, one write); a fault on the write reported a read in the SSW. As 8.
43. With the PMMU on, the destination read that 8 and 42 answer without a bus cycle was still
    translated: on an invalid page CLR, Scc, MOVE from SR/CCR and PACK/UNPK faulted as a READ.
    The read is now untranslated and the write faults as a write.
44. A traced instruction lost its trace across a bus error in three ways (UM 8.1.7: the trace
    follows the resumed instruction's completion): a MOVE to a register completed by the
    handler skipped it and traced the next; a CAS/TAS the handler completed was not traced; and
    a traced JMP/JSR into an empty slot let the target's fetch fault win over the trace. A
    prefetch fault is now taken only when the word is used (UM 8.1.2), after the trace.
45. A traced instruction whose last write faulted from the write pending buffer, after the
    instruction had ended, lost its trace: the bus error won at the boundary, cleared the
    pending trace, and after the handler's RTE the next instruction was traced instead
    (UM 8.1.12: the trace completes after the bus error's handler). The format $A frame's
    internal word now carries the owed trace and the instruction's length, and the RTE of a
    completed write ends with that trace, naming the instruction.

### Since 2026-11-02: the regression in fix 38

46. Fix 38's CCR restore fired on page faults as well (a regression of 2026-10-25, in the
    20261102 release). Its gate used the RW and FC latched at the last external bus error,
    which a PMMU fault never updates, so once any data read had bus-errored (a Macintosh ROM's
    slot probing at boot) every later page fault taken through the deferred dispatch stacked
    the CCR from before its instruction. A restarted instruction recomputed its flags; a
    completed last write (Format $A, only the write replayed) lost them: `move.l a0,(xxx).l`
    with A0 = 0 then `beq` branched on the flags from before the move (A/UX's cc, "Memory
    fault" on every run). The gate now excludes PMMU faults.

### Since 2026-11-24: frames on an odd stack

47. RTE read its frame's format word from the frame's last bus beat only. The 68030 allows an
    odd A7; a frame there splits the format word over two beats, and the kernel took the vector
    offset's low byte for the format ($68: format $6), a false format error (vector 14). The
    IIci ROM's video driver (SetEntries) builds a table on the stack with an odd A7, and the VBL
    interrupt taken there crashed palette-animating games (Prince of Persia: "Spurious
    interrupt", system error 28). The word is now assembled from all its beats. Present since
    the import (its 16-bit bus never split a word); every core.
48. A format error stacked its frame from A7 as it was when the RTE was decoded, before the
    previous instruction's update had reached the register file: after `MOVEM.L (A7)+,list`
    the frame landed the popped registers' length below the stack. A7 is now taken when the
    RTE reads the frame.

## Known open (deferred)

- A PMMU instruction's full-format EA is wrong when no fault occurs.
- `PMOVE.W (xxx).L,MMUSR` reads the word at the operand + 2.
- The kernel accepts PMOVE with a Dn or An operand, which the 68030 has no form for.
- CAS/CAS2/TAS set the M bit at the write, not at the RMC read as UM 9.5.3.1 says.

No known software uses these forms.

- A bus-error frame's pipe stage words (stage B, the DOB on a read) are not the UM's; nothing
  reads them on the way back.
- Completion (fix 39) holds 32 operands an instruction; a bus error inside the handler loses
  the outer instruction's log.
- **Rerun repeats earlier accesses.** When a handler returns with DF set (the normal page-fault
  path: fix the page, RTE), the 68030 reruns only the faulted bus cycle (UM 8.2.3). This kernel
  re-executes the whole integer instruction, so the instruction's earlier reads and writes go out
  again. A coprocessor (FPU) instruction resumes at its faulted transfer, but a misaligned operand
  split across the faulting page runs its first bus cycle again (the bytes before the fault).
  Harmless when those accesses are RAM: the same bytes come back and go out. Not harmless when an
  earlier access is an I/O register with a read side effect - an interrupt flag cleared on read, a
  FIFO that advances - e.g. `move.l (a1),(a0)+` copying a FIFO word into a paged-out buffer reads
  the FIFO twice and loses a word. The SE/30 and IIcx are unaffected (A/UX pages only user memory,
  and its user processes do not touch I/O). **A machine that pages memory while software touches
  hardware directly (an Amiga under VMM/GigaMem, NetBSD or Linux) can lose data.** To be fixed
  before this CPU is offered to other cores: a true continuation (the earlier operands from fix
  39's replay log, only the faulted cycle live, a split operand's bytes kept in the frame).
- A five-byte bit field whose first (long) cycle is completed by the handler gets its fifth
  byte from the replay instead of a second bus cycle.
- **RTE does not validate its frame first.** The 68030 checks both ends of the frame before
  loading it: a bus error there is a bus error exception (its frame stacked below the faulty one,
  left intact), and a bus error once loading has begun halts (UM 8.2). This kernel reads the frame
  straight through: a fault on the far end gives the 68030's bus error, but a fault on the first
  word loads a junk PC and halts by an address error, and a fault on a middle long is a bus error
  instead of the halt. Only an RTE whose own frame is unreadable (a faulting supervisor stack)
  sees it; no known system has one.
- **Level 7 is taken on the level, not the transition.** The 68030 takes a level-7 (NMI) request
  once each time the request rises to 7 from a lower level (UM 8.1.9); this kernel takes it at
  every instruction boundary for as long as the request stays at 7. Our cores hold the interrupt
  button's request from its press to the level-7 acknowledge, so a press gives one interrupt. **A
  machine that holds IPL at 7 (a debugger switch wired straight to the pins) re-enters its NMI
  handler until the request is lowered.**
- A trace owed by an RTE under T0 (trace on change of flow) whose own replayed write faults
  late is taken after the second handler and names the replayed instruction. The UM does not
  say what the 68030 does here; only a bus-error handler that sets T0 itself can reach it.

## How it was tested

Seam benches in ModelSim and Icarus Verilog: the bus beats at every port size and alignment;
the ROM's MMU contract on the PMMU alone; generated sweeps of fault transparency (every split
point of every extension-word and operand shape faulted, user and supervisor, caches on and
off, interrupts at every clock around a fault, copy-on-write straddles, page-table pointers
invalid or write-protected, random programs compared run against run; an interrupt at every
clock of every external bus-error and trap shape, under handlers that abort, rerun and
complete, with trace on and off, on the SE/30 and the IIcx's NuBus timeout); the 68882 against
WinUAE's corpus and a bit-exact model. Since 2026-11-10 the fault sweeps start each case after a
preamble of earlier exceptions (an external bus error, a level-2 interrupt, page faults including
a format $A write and one inside an FPU dialog, a trace), so a latch one exception sets and a
later one reads is never fresh from reset (fix 46 had passed benches that started from reset);
the condition codes start from every flag's opposite, a bus error is nested in every page
fault's handler, and a traced MOVES faults with its trace owed. Since 2026-11-24 the
coprocessor programs (every frame format and its RTE, interrupts inside dialogs, page faults)
also run with the supervisor stack one, two and three bytes off alignment. On the board: Mac OS
6.0.5-7.5.5 and A/UX 3.1 with its X11 clients, A/UX among them under memory pressure (paging);
NetBSD 11.1 multi-user on both cores; The Pawn's empty-slot read (fix 37) on both cores; Prince
of Persia on the IIci (fix 47). The benches belong to the SE/30 project and can be shared.

## Licence

LGPL-3.0-or-later, as the TG68K files' headers. The 68882 is GPL-2.0-or-later with the rest of
the core.
