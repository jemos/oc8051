# Fix: JNB falls through when the polled bit is 0

## Status

Investigation. Root cause is partially confirmed but not yet pinpointed at
a single signal. The first cycle of work on this branch is to nail the
mechanism, then write the fix.

## Symptom

Running the Hello! UART test program (see `hello_world_fpga` branch) the
sequence `MOV SBUF,#'X' ; JNB TI,$ ; CLR TI` does not block at the JNB.
The CPU walks past it, re-enters the next `MOV SBUF`, clobbers `sbuf_txd`
mid-frame, and the UART never completes a byte (`tx_done_events = 0` for
the whole sim). Numbers from the last working session:

- 34,617 SBUF writes in 10 ms (would be ~58 if JNB blocked each frame).
- 10,076 `shift_tr` rising edges (correct — Timer 1 / UART clock OK).
- 14 monitor "characters" decoded, all garbage (`[0x80]` repeating).

The first JNB after reset *does* take its branch — `pc_buf` goes 0x14 →
0x11 once. The *second* re-decode of that same JNB at 0x11 falls through
(pc_buf 0x11 → 0x15), and the CPU then runs the loop body unblocked.

## Two-cycle JNB execution

JNB is a two-state instruction in `oc8051_decoder.v`:

| Cycle | `state` | Action                                                 |
|-------|---------|--------------------------------------------------------|
| 1     | `2'b00` | `bit_addr=1`, `ram_rd_sel=RRS_D` so `adr0` = op2 = bit address. `comp_sel=CSS_BIT`. `pc_wr=PCW_N`. State transitions to `2'b10`. |
| 2     | `2'b10` | `bit_addr=1`, `comp_sel=CSS_BIT`. `pc_wr=!eq`. State transitions to `2'b01`, then `2'b00`. |

`eq` comes from `oc8051_comp.v` with `sel=CSS_BIT`, which gives
`eq = b_in`. `b_in` is the SFR's `bit_out` — registered with 1-cycle
delay (see `oc8051_sfr.v` ~ line 670: `bit_out <= scon[adr0[2:0]]`).

So in cycle 2 the `b_in` the comparator sees was sampled from `scon[1]`
during cycle 1 (which is correct). At cycle 2, `pc_wr = !eq = !TI` and
the PC update happens.

## What's actually breaking

The first JNB at 0x11 reads `TI=0`, sets `pc_wr=1`, branches to 0x11. ✓

The second JNB at 0x11 reads `TI=1` even though the UART has not
completed. Three candidate mechanisms — only one is the real one and we
need to isolate which:

1. **`bit_out` carries stale data from a *different* address.** Between
   the first and second JNB, the CPU is in the pc_wr_r2 stall and
   `op_pos<=4` reset path. During this, `adr0` may not be driven to
   0x99 every cycle. If the most recent `adr0` sample with `bit_addr=1`
   was an address other than `0x99` whose bit happens to be 1 (e.g.
   TR1 / TCON.6 which is set by SETB TR1 at init), `bit_out` would
   carry that bit at JNB's cycle-2 sample point.

2. **`comp_wait` masking.** `oc8051_sfr.v` (~line 550) ANDs `eq` with
   `!comp_wait` (combinational `comp_wait`) that detects same-cycle
   write/read hazards on the same SFR. A spurious `comp_wait=1` would
   make `eq=0`, and `pc_wr = !eq = 1`, *forcing* the branch — but the
   visible symptom is the opposite (fall-through), so `comp_wait` would
   have to be doing the opposite: zeroing `eq` is "branch", so to fall
   through we need `eq=1`. Less likely, but worth ruling out.

3. **`pc_wr` is asserted but suppressed.** `mem_wait` (combinationally
   `dmem_wait || imem_wait || pc_wr_r2`) gates the decoder. If the
   second JNB's state=10 happens to coincide with `pc_wr_r2=1` from the
   *first* JNB's branch still propagating, the decoder's
   `state_dec = wait_data ? 2'b00 : state` could mis-route, and the
   `pc_wr` path could be skipped.

(1) is the leading hypothesis and matches a known shape: the prior
session noted that `OC8051_CSS_DC = 2'b01 = OC8051_CSS_DES`, so any
instruction that doesn't drive `comp_sel` explicitly falls into the DES
comparator. For non-JNB cycles between the two JNB executions, if those
instructions also assert `bit_addr=1` with a different `adr0`, they
overwrite `bit_out`.

## Investigation plan

Two-step. We instrument first, fix second.

### Step 1 — confirm which signal goes wrong

Add a one-shot trace block to the testbench that snapshots, on every
posedge for the first 200 cycles after the second JNB's state goes to
`2'b10`, these signals:

- `tb_oc8051_sea.cpu.oc8051_decoder1.state`
- `tb_oc8051_sea.cpu.oc8051_decoder1.op_cur`
- `tb_oc8051_sea.cpu.oc8051_decoder1.comp_sel`
- `tb_oc8051_sea.cpu.oc8051_decoder1.bit_addr`
- `tb_oc8051_sea.cpu.oc8051_decoder1.pc_wr`
- `tb_oc8051_sea.cpu.oc8051_decoder1.eq`
- `tb_oc8051_sea.cpu.oc8051_sfr1.adr0`
- `tb_oc8051_sea.cpu.oc8051_sfr1.bit_out`
- `tb_oc8051_sea.cpu.oc8051_sfr1.comp_wait`
- `tb_oc8051_sea.cpu.oc8051_sfr1.wait_data`
- `tb_oc8051_sea.cpu.oc8051_sfr1.oc8051_uatr1.scon` (so we can see TI)
- `tb_oc8051_sea.cpu.oc8051_memory_interface1.pc_wr_r2`

Expected reading for each hypothesis:

- (1) is true if `bit_out=1` at the JNB cycle-2 sample point while
  `scon[1]=0`, and the immediately-prior `adr0` on a cycle with
  `bit_addr=1` was *not* 0x99.
- (2) is true if `comp_wait=1` at the JNB cycle-2 sample point and
  `bit_out` is correct.
- (3) is true if `pc_wr=1` at the JNB cycle-2 sample point but the
  PC update never lands in `pc_buf`.

### Step 2 — write the fix

Different fix per hypothesis:

- **(1) — stale bit_out:** make the comparator drive `bit_out` from a
  combinational read at the moment `eq` is consumed. The cleanest
  surface is `oc8051_sfr.v`: provide a second, combinational
  `bit_out_c` for the comparator path, leaving the registered
  `bit_out` for the writeback path. Or — gate the `bit_out` register
  so it only updates when `bit_addr=1` (preventing other instructions
  from polluting it). The latter is a smaller diff.

- **(2) — comp_wait:** narrow the `comp_wait` formula so it doesn't
  fire on the JNB→JNB sequence. The current expression in
  `oc8051_sfr.v` (~line 550) checks `comp_sel==CSS_BIT &
  (adr1[7:3]==adr0[7:3]) & (~&adr1[2:0]) & we & !wr_bit_r`. If `we=1`
  during JNB execution from a prior instruction's tail (registered
  `wr_o`), this can spuriously fire. Fix would be to additionally
  gate on the *current* `bit_addr` request and the matching address.

- **(3) — suppressed pc_wr:** the `pc_wr_r/_r2` pipeline registers may
  need an extra stage of clear before the next branch can fire, or
  the `mem_wait` condition needs to mask the second `pc_wr` rather
  than the first.

### Step 3 — verify

1. Re-run `bash syn/vivado/run_sim.sh` (after rebasing
   `hello_world_fpga` onto this branch, or temporarily cherry-picking
   the testbench commit) with full `Hello! UART` program. Expect:
   - `tx_done_events` > 0
   - 8 chars decoded in the first ~1.4 ms, and the monitor prints
     `Hello!` (followed by a `[UART]` newline tag)
   - `sbuf_writes` ≈ `tx_done_events` (one write per completed frame)
   - `shift_tr_events` unchanged from current baseline (~10,000 in
     10 ms) — Timer 1 / shift clock untouched.

2. Re-run the OC8051 self-test (`bench/verilog/oc8051_tb.v` with
   `bench/in/serial_test.in`) to confirm the fix doesn't regress
   existing serial-mode coverage.

## Files expected to change

- `rtl/verilog/oc8051_sfr.v` — most likely the single edit point for
  hypotheses (1) and (2).
- `rtl/verilog/oc8051_decoder.v` — possible second edit if the JNB
  state machine is part of the fix (hypothesis 3).
- `rtl/verilog/oc8051_memory_interface.v` — possible if the `pc_wr_r2`
  pipeline needs adjustment (hypothesis 3).

Do *not* edit `rtl/verilog/oc8051_comp.v` — the comparator is doing
the right job with the inputs it sees; the bug is in what's fed to it.

## Notes for whoever picks this up

- The SEA testbench will need to be brought across (rebase
  `hello_world_fpga` onto the fix when ready, or pull
  `syn/vivado/tb_oc8051_sea.v` and friends with the testbench commit)
  to reproduce locally.
- The fix should land on `master`, then `hello_world_fpga` rebases
  onto the new master so the system branch picks the fix up cleanly.
- This is an IP bug, not a system bug. Don't bake assumptions about
  the SEA board into the fix.
