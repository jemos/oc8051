# CLAUDE.md

Notes for AI assistants working in this repository.

## What this is

A study/port of the [OpenCores OC8051 core](http://opencores.org/project,8051)
with a Spartan-7 "SEA board" bring-up under `syn/vivado/`. The original IP is
on `master`; the active work happens on:

- `fix/jnb-bit-read-hazard` — IP bug fixes + the functional simulation
  testbench used to find and verify them.
- `hello_world_fpga` — branches off `fix/...` and adds the FPGA target
  (Vivado project, board pin constraints, top-level wrapper).

`PLAN.md` (on the fix branch) is the live design doc for the JNB
investigation and contains the trace evidence the diagnosis came from.

## IP bugs found and fixed

All four are reachable from a stock OC8051 — none of them are SEA-board
specific. They show up the moment you wire a real UART program to the WB
instruction interface.

### 1. Timer 1 Mode 2 sticks `tf1` high when `TH1 == 0xFF`

**File:** `rtl/verilog/oc8051_tc.v` (Mode 2 path).
**Effect:** the UART never sees a rising edge on `t1_ow`, so `shift_tr`
fires once and the transmitter stalls after the first bit.
**Status:** not patched in RTL — the workaround in `syn/vivado/program.hex`
uses `TH1 = TL1 = 0xFE` (the IP's own `asm/serial_test.asm` uses `0xEC` for
the same reason).
**How to spot:** `tf1` stuck at 1 in waveform; `shift_tr_events` stops
growing after the first character.

### 2. `oc8051_ram_64x32_dual_bist` declares 8-bit ports on a 64×32 RAM

**File:** `rtl/verilog/oc8051_ram_64x32_dual_bist.v` (port declarations).
**Effect:** Vivado emits "actual bit length 32 differs from formal bit
length 8" and silently truncates the icache data path to 8 bits, breaking
`OC8051_CACHE` mode entirely.
**Fix:** widen `dat0_o`, `dat1_o`, `dat1_i` and `rd_data` to `[31:0]`
(commit `ad6ae75`).
**How to spot:** the warning at elab time, or `OC8051_CACHE`-mode sims
that read all-X for upper bytes.

### 3. A registered ROM `dat_o` desyncs `idat_cur` from `pc_buf`

**File:** `syn/vivado/oc8051_wb_rom.v` (sim-side ROM, not stock IP).
**Effect:** OC8051_WB without an icache feeds adr_i straight to the ROM
and expects current-cycle data. A clocked `dat_o <= mem[adr]` lags by
one fetch, so the `idat_cur` sliding window skips fetches and the
decoder reads random opcode bytes.
**Fix:** drive `dat_o` combinationally; keep `ack_o` registered. Also
handle non-aligned addresses (SJMP/JNB targets are rarely 4-byte
aligned) by reading two adjacent words and shifting.
**How to spot:** `idat_cur` 4–8 bytes behind `pc_buf` in
`oc8051_memory_interface.v`; op_in shows bytes from one or two fetches
ago.

### 4. `JNB`/`SJMP` walks past the branch target after fixing #3

**File:** `rtl/verilog/oc8051_memory_interface.v`.
**Effect:** the JNB itself fires `pc_wr` correctly (`eq=0`, branch
taken), `pc_buf` lands on the target. But during JNB's state=10/01
cycles the decoder drops `istb`, the WB ack collapses, and the
`idat_cur` update — gated by `(iack & (inc_pc | pc_wr_r2))` — sees
`iack=0` on the `pc_wr_r2` cycle and skips. By the time `iack` returns
one cycle later, `pc_wr_r2` has deasserted and the decoder is already
in state=00 reading from the stale window. It decodes the byte right
after the target and walks straight through the loop body.

**Fix (commit `43370c4`):** register `pc_wr_r2` once more into a
`pc_wr_r3`:

- OR `pc_wr_r3` into `mem_wait` so the decoder stalls one extra cycle
  after `pc_wr_r2`;
- hold `op_pos` at 4 across `pc_wr_r2 || pc_wr_r3`;
- hold `pc_buf` across `pc_wr_r3` so the prefetch doesn't slide ahead
  and overwrite the just-captured target window.

**How to spot:** `sbuf_writes` orders of magnitude higher than
`tx_done_events` — the CPU is racing through MOV SBUF instructions
without the JNB blocking. Trace pattern:

```
state=10 pc_wr=1 eq=0           <- JNB branches
state=01 pc_buf=target          <- target lands
state=00 pc_wr_r2=1 idat=stale  <- stall cycle, but idat still stale
state=00 idat=stale op=<post-target byte>  <- DECODER USES STALE
state=00 idat=updated           <- one cycle too late
```

## Working in this repo

- The OC8051 RTL files come from OpenCores; treat changes there as
  IP-level fixes (commit messages should explain *why* it's broken
  upstream, not just what changed).
- The board-specific stuff is `syn/vivado/oc8051_sea*.{v,xdc}` plus
  `create_project.tcl`; everything else under `syn/vivado/` is the
  sim infrastructure shared with the fix branch.
- Simulation: `cd syn/vivado && bash run_sim.sh`. Needs Vivado 2022.2.
- The Hello! testbench prints to stdout via `$display`/`$write` and
  prefixes a `[J]` block of per-cycle JNB diagnostics if any JNB
  hits state=10 during the run. `tx_done_events`, `sbuf_writes` and
  `shift_tr_events` are the three numbers worth checking first.
- `bench/verilog/oc8051_tb.v` with `bench/in/serial_test.in` is the
  upstream serial regression — useful as a second opinion when
  touching `oc8051_uart.v`, `oc8051_sfr.v` or the JNB path.

## Open issue: garbled UART output on Hello!

After the JNB fix the CPU correctly waits at each JNB, completes
each UART frame, and `tx_done_events ≈ sbuf_writes`. But the
decoded output is `Hlo<CR>...` (then `[0x80][0xb1][0xbd]5` repeating)
instead of `Hello!\r\n` — every other character is dropped or
garbled, and after the first message the data turns to noise.

We've ruled out the testbench monitor (the clk-synchronous FSM in
`tb_oc8051_sea.v` from commit `c185b66` reproduces the same output
as the original `@(negedge)` version), so this is a real CPU/UART
bug downstream of the JNB fix. Likely candidates: (a) MOV SBUF
takes byte data from a stale register on the second character,
(b) the post-JNB-exit fetch alignment is wrong by one byte and the
decoder lands on `MOV SBUF,#data+1`'s byte instead of `MOV SBUF`
itself, or (c) a separate hazard around CLR TI ↔ MOV SBUF when
they share `adr1=0x99`.

This is left for a future investigation — track in a new branch
off `fix/jnb-bit-read-hazard`.
