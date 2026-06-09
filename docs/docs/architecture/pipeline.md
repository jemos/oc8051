# Pipeline & Execution Model

## Overview

The OC8051 is **not** a classic multi-stage pipeline. It is better described as a **single-issue, variable-latency execution engine with instruction prefetch overlap**. There is no separate IF/ID/EX/WB pipeline register chain. Instead, the decoder holds the entire execution state in a 2-bit counter (`state`) that counts down from a starting value determined by the instruction's complexity.

---

## The `state` counter

The decoder's `state` register is the central scheduling mechanism:

```verilog
// from oc8051_decoder.v
reg [1:0] state;

assign rd = !state[0] && !state[1] && !wait_data;  // fetch new instruction
```

| `state` value | Meaning |
|---|---|
| `2'b00` | Idle / ready — fetch next instruction, latch `op_in` |
| `2'b01` | Executing extra cycle (last extra cycle) |
| `2'b10` | Executing extra cycle (second-to-last) |
| `2'b11` | Executing extra cycle (first; also the reset state) |

On reset, `state` is forced to `2'b11`. The machine counts down (`11→10→01→00`) before accepting the first instruction, giving the instruction fetch time to return valid data.

### How instructions set the counter

When `state == 00` and a new opcode arrives on `op_in`, the decoder latches it and sets `state` based on how many *additional* cycles that instruction needs:

| Instruction class | Starting `state` | Total clock cycles |
|---|---|---|
| Most ALU, MOV, bit ops | `2'b00` (no change) | **1 cycle** |
| Conditional jumps, SJMP, DJNZ, LCALL, AJMP, ACALL, MOVX | `2'b10` | **2 cycles** |
| RET, RETI, MOVC, MUL, DIV | `2'b11` | **3 cycles** |

The state machine transitions: `2'b11 → 2'b10 → 2'b01 → 2'b00` (via `default`).

---

## Instruction prefetch overlap

The signal `istb` (instruction strobe — requests the next fetch) is asserted whenever `state[1] == 0`, meaning during states `00` and `01`:

```verilog
assign istb = (!state[1]) && stb_i;
```

This means that **while the current instruction is in its last execution cycle** (`state == 01`), the core has already issued a Wishbone strobe for the next instruction's bytes. If the memory responds in time, there is no fetch bubble between consecutive instructions.

The timing diagram below shows a 1-cycle instruction followed by a 2-cycle instruction:

<script type="WaveDrom">
{
  "signal": [
    { "name": "clk",       "wave": "p........." },
    { "name": "state",     "wave": "=.=.==.=.=", "data": ["00","00","10","01","00","00"] },
    { "name": "rd",        "wave": "1.1.0..1.1", "node": "..a....b" },
    { "name": "istb",      "wave": "1.1..1.1.1" },
    { "name": "iack_i",    "wave": "0.1.0.1..1" },
    {},
    { "name": "Instr A",   "wave": "x.=.......", "data": ["op_in"] },
    { "name": "Instr B",   "wave": "x...==....", "data": ["op_in","executing"] },
    { "name": "Instr C",   "wave": "x.......=.", "data": ["op_in"] }
  ],
  "edge": ["a~>b fetch overlap"],
  "head": { "text": "1-cycle instruction A, followed by 2-cycle instruction B" }
}
</script>

!!! note "WaveDrom rendering"
    The waveform above requires JavaScript. If viewing the built HTML site, it will render as an interactive timing diagram. In the raw Markdown it appears as a `<script>` block.

---

## Stall signals

Two independent stall signals can freeze the state machine:

### `mem_wait` — memory not ready

```verilog
assign mem_wait = dmem_wait || imem_wait || pc_wr_r2;
```

| Component | Cause |
|---|---|
| `imem_wait` | Instruction fetch Wishbone transaction outstanding (waiting for `iack_i`) |
| `dmem_wait` | External data access (`MOVX`) Wishbone transaction outstanding (waiting for `wbd_ack_i`) |
| `pc_wr_r2` | PC was just updated (branch taken) — stall 2 cycles to flush prefetched bytes |

When `mem_wait` is asserted, the `state` counter freezes, `op_cur` is forced to `8'h00` (NOP), and no writes occur.

### `wait_data` — SFR read latency

The SFR module's output (`sfr_out`) is a **registered** signal — it is valid one cycle after the read address is presented. When an instruction reads an SFR and uses the result in the same pipeline slot (e.g., `MOV A, TH0`), the memory interface asserts `wait_data` for one cycle to let the registered data settle.

When `wait_data` is asserted:
- The ALU is forced to NOP (`alu_op = OC8051_ALU_NOP`)
- Writes are suppressed (`wr_o = 0`)
- The `state_dec` value used by the combinational decode logic is held at `2'b00`, so the decoder re-evaluates with the buffered opcode rather than advancing

---

## Datapath signal flow for a typical instruction

The following shows the combinational path for a 1-cycle arithmetic instruction (e.g., `ADD A, Rn`):

```mermaid
sequenceDiagram
    participant MEM as memory_interface
    participant DEC as decoder
    participant ASEL as alu_src_sel
    participant ALU as alu
    participant ACC as acc / sfr

    MEM->>DEC: op1_n (opcode byte, latched from 32-bit fetch)
    DEC->>ASEL: src_sel1, src_sel2 (operand mux select)
    DEC->>ALU: alu_op (operation code)
    DEC->>ACC: wr_sfr (write enable)
    ASEL->>ALU: src1, src2 (from ACC, RAM, op2, DPTR, PC...)
    ALU->>ACC: des1, des_acc (result)
    ALU->>MEM: desCy, desOv (flags → PSW)
```

All of this happens within one clock period. The result is registered into `acc` (via `oc8051_acc`) on the next rising edge.

---

## Multi-cycle example: `LCALL addr16`

`LCALL` (long call) is a 3-byte instruction that takes 2 cycles:

**Cycle 1** (`state = 2'b10`):

- Decode phase: `op_in` = `0x12` (LCALL opcode), `op2` and `op3` carry the 16-bit target address
- PC is not yet updated; decoder asserts `pc_wr` with select for "load from op2:op3"
- SP is pre-decremented; return address high byte is written to stack

**Cycle 2** (`state = 2'b01`, last extra cycle):

- Return address low byte is written to stack
- PC takes the new value
- `rd` is de-asserted during cycle 1 (state != 00), re-asserted as state reaches 00 on the next clock
- `istb` is asserted during cycle 2 (state[1] = 0) to pre-fetch at the new PC

---

## Branch penalty

When a branch is taken, `pc_wr` fires and the new PC is loaded. The `pc_wr_r2` register holds the stall for 2 cycles to prevent the already-fetched (wrong-path) bytes from being consumed. This is a fixed 2-cycle penalty on every taken branch.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Executing: reset countdown done
    Executing --> ExtraC1: multi-cycle instr\n(state = 2'b10 or 2'b11)
    ExtraC1 --> ExtraC2: state = 2'b11 case
    ExtraC1 --> Executing: state = 2'b10 case\n(last extra cycle done)
    ExtraC2 --> ExtraC1
    Executing --> MemWait: mem_wait asserted
    MemWait --> Executing: mem_wait deasserted
    Executing --> SFRWait: wait_data asserted
    SFRWait --> Executing: wait_data deasserted
```
