# Fix: JNB falls through when the polled bit is 0

## Status

Step 1 instrumentation has run. **The original "bit-read hazard"
hypothesis is wrong** — JNB's `pc_wr` does fire with `eq=0` and
`pc_buf` does land on the target. The actual bug is upstream of the
JNB itself: after a branch, `idat_cur` stays stale for one or two
cycles while `pc_buf` already points at the target, so the decoder
reads the byte that *was* after the target (in the old prefetch
window) instead of re-decoding the branch target. See **Step 1
findings** below before reading the rest.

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

## Step 1 findings (from `[J]` trace in syn/vivado/tb_oc8051_sea.v)

Sample line format:

```
[J] jnb# st op  csel ba pcwr eq | adr0 bo cw wd scon | pcwr2 pc pcbuf opp adr ia idat_cur idat_old
```

### What the trace actually shows for JNB #1 (the `JNB TI,$` at 0x11)

```
[J] 1 10 30  11 1 1 0 | 00 0 1 0 50 | 0  0014 0018 4 0018 0 997599c2 fd993048   ← state=10, pc_wr=1, BRANCH
[J] 1 01 30  01 0 0 x | 00 0 1 0 50 | 0  0014 0011 4 0018 0 997599c2 fd993048   ← state=01, pc_buf=0x11 (target!)
[J] 1 00 00  01 0 0 x | 00 0 1 0 50 | 1  0014 0011 4 0011 0 997599c2 fd993048   ← state=00, pc_wr_r2=1, adr→0x11
[J] 1 00 c2  01 1 0 x | 99 0 1 0 50 | 0  0011 0015 4 0011 1 997599c2 fd993048   ← op_cur=0xc2 (CLR), pcbuf=0x15, iack=1
[J] 1 00 75  01 0 0 1 | 05 0 1 0 50 | 0  0013 0019 2 0019 1 c2fd9930 997599c2   ← idat_cur FINALLY = bytes 0x11-0x14
```

Reading this:

- The JNB at 0x11 fires `pc_wr=1` with `eq=0` (TI=0 in scon=0x50). ✓
- `pc_buf` updates to 0x11 (the target). ✓
- One cycle later `pc_wr_r2=1` and the address bus to the ROM
  switches to 0x11 (re-fetch the target). ✓
- ROM `iack` arrives one cycle after that (`ia=1` in line 4).
- **But `idat_cur` is still the *old* window `997599c2` = bytes
  0x14-0x17.** At `op_pos=4` (default mapping → `op1 = idat_cur[7:0]`)
  the decoder reads `0xc2` — the CLR opcode at byte 0x14, *not* the
  JNB at byte 0x11.
- One more cycle later `idat_cur` finally updates to `c2fd9930` =
  bytes 0x11-0x14, but by then the decoder has already committed to
  CLR and is walking forward through the loop body (`CLR TI` → `MOV
  SBUF,#'e'` → `JNB TI,$ ` at 0x19 → `CLR TI` at 0x1c → …).

Every subsequent JNB does the same thing: branch fires, `pc_buf`
lands on the target, but `idat_cur` is one fetch behind so the
decoder *re-executes the loop body that lived between the branch
target and the JNB it just branched from*. The UART therefore gets a
new `MOV SBUF` before the previous transmission completes, `tx_done`
never asserts, and the monitor never sees a clean byte.

### Why "bit-read hazard" looked like the culprit

`oc8051_sfr.v` lines 660–667 do contain a real hazard: when a byte
write to `SBUF` (`adr1 = 0x99`, `wr_bit_r = 0`) is in flight at the
same time as a bit read of `TI` (`adr0 = 0x99`), the SFR steals
`bit_out` from the writing data — for `MOV SBUF,#0x6F` (`'o'`) and
`MOV SBUF,#0x0A` (`'\n'`) bit 1 is *set* so `bit_out=1` momentarily
and `eq` flips to 1. The trace confirms this happens (`JNB #5` row 1
shows `bo=1 wd=1` after MOV SBUF #'o'). But `wait_data` *also* fires
on the same condition, the decoder stalls one cycle, and by the next
posedge `bit_out` has been refreshed from `scon[1]` (=0) and the
branch fires. So the bit-read hazard is real but it does **not**
cause fall-through.

### The actual bug: idat_cur lag on branch

The update path in `oc8051_memory_interface.v`:

```
always @(posedge clk or posedge rst)
  if (rst) ...
  else if ((iack_i | ea_rom_sel) & (inc_pc | pc_wr_r2)) begin
    idat_cur <= idat_i;
    idat_old <= idat_cur;
  end
```

needs `iack_i = 1` to commit a new prefetch word. During JNB the
decoder drops `istb` (state=10 has `state[1]=1`, so
`istb = !state[1] & stb_i_decoder` = 0), the WB interface drops
`stb_o`, and the ROM drops `ack_o`. So during the JNB's state=10
and state=01 cycles `iack_i = 0`, and the cycle where `pc_wr_r2`
asserts coincides with `iack_i = 0` — the update doesn't fire on
the cycle the branch commits. By the time `iack_i` returns to 1
(one cycle later, when state=00 and the ROM has responded to the
new address) the decoder is already running with the old window.

The half-stale `idat_cur` then maps `op_pos=4` to whichever byte
sat at offset 0 of the *previous* fetch — which is the byte at the
end of the loop body, not the target.

## What changes for the fix

- The fix lives in `oc8051_memory_interface.v` (idat / op_pos path),
  not in `oc8051_sfr.v`.
- Option A: stall the decoder one extra cycle after `pc_wr_r2`
  until `iack_i` arrives so `idat_cur` has the new window before
  state=00 re-decodes. Concretely, OR `pc_wr_r2 & !iack_i` into
  `mem_wait` (or feed an explicit `imem_wait_r` covering the
  post-branch fetch hole). Minimal RTL diff, no logic change to the
  decoder.
- Option B: gate the `op_pos` reset on `iack_i` so `op_pos<=4`
  only fires when the new data is actually present. Requires moving
  the `op_pos<=4` branch out of the `pc_wr_r2`-triggered block at
  ~line 851 and making it `iack_i & pc_wr_r2`.
- Option C: let the decoder pull from `idat_i` (the bus) directly
  on the first post-branch state=00 cycle, bypassing `idat_cur`.
  Largest diff, easiest to get wrong.

Option A is the leading fix. Verify with the same `[J]` trace —
after the fix, the cycle after `pc_wr_r2=1` should still be `state=00`
**with `mem_wait=1`** and `op_cur` undriven; the cycle after that
should have `iack=1`, `idat_cur` updated to the target window, and
`op_cur = 0x30` (JNB) decoded again from the target. The CPU should
loop at the JNB until TI is set, the UART should complete the byte,
and the monitor should print `Hello!`.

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
