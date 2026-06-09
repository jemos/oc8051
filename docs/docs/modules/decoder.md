# Instruction Decoder

**Source:** `rtl/verilog/oc8051_decoder.v` (~2700 lines)

---

## Overview

`oc8051_decoder` is the largest module and the brain of the CPU. It takes the current opcode byte (`op_in`) and produces all control signals that drive the datapath for one clock cycle. It also manages the multi-cycle `state` counter that stretches execution to 2 or 3 cycles for complex instructions.

For the cycle-by-cycle timing model, see [Pipeline & Execution Model](../architecture/pipeline.md).

---

## Inputs and outputs

### Inputs

| Signal | Width | Description |
|---|---|---|
| `op_in` | 8 | Current opcode byte from `memory_interface` |
| `eq` | 1 | Comparator result (branch taken condition) from `oc8051_comp` |
| `mem_wait` | 1 | Memory stall — freeze all state |
| `wait_data` | 1 | SFR read latency stall |

### Control outputs (combinational)

| Signal | Width | Destination | Description |
|---|---|---|---|
| `alu_op_o` | 4 | `oc8051_alu` | ALU operation code |
| `src_sel1` | 3 | `oc8051_alu_src_sel` | ALU operand 1 source mux |
| `src_sel2` | 2 | `oc8051_alu_src_sel` | ALU operand 2 source mux |
| `src_sel3` | 1 | `oc8051_alu_src_sel` | ALU operand 3 source mux |
| `cy_sel` | 2 | `oc8051_cy_select` | Carry input select |
| `ram_rd_sel_o` | 3 | `memory_interface` | RAM read address source |
| `ram_wr_sel_o` | 3 | `memory_interface` | RAM write address source |
| `bit_addr` | 1 | `ram_top`, SFRs | Instruction is bit-addressable |
| `psw_set` | 2 | `oc8051_psw` | Update CY/OV/AC from ALU |
| `comp_sel` | 2 | `oc8051_comp` | Comparator input select |
| `pc_wr` | 1 | `memory_interface` | Write new value to PC |
| `pc_sel` | 3 | `memory_interface` | New PC source select |
| `rmw` | 1 | `oc8051_ports` | Read-modify-write for port instructions |
| `rd` | 1 | `memory_interface` | Fetch next instruction (advance PC) |
| `istb` | 1 | `memory_interface` | Issue instruction prefetch strobe |
| `mem_act` | 3 | `memory_interface` | External bus action (MOVX/MOVC) |

### Registered outputs (clocked)

| Signal | Width | Description |
|---|---|---|
| `wr_o` | 1 | Write to internal RAM or SFR |
| `wr_sfr_o` | 2 | Write destination for SFR (ACC1/ACC2/DPTR) |

---

## Two-phase decode structure

The decoder uses **two `always` blocks** driven by the same `op_cur`:

1. **Combinational block** (`always @(op_cur or eq or state_dec or mem_wait)`): produces `alu_op`, `src_sel*`, `cy_sel`, `ram_rd_sel`, `ram_wr_sel`, `pc_wr`, `pc_sel`, `comp_sel`, `bit_addr`, `psw_set`, `rmw`, `mem_act`. These are available within the same clock cycle the opcode is presented.

2. **Registered block** (`always @(posedge clk)`): clocks `wr`, `wr_sfr`, `src_sel*` into registers. The write signals are delayed by one cycle so that the ALU has time to compute its result before the write occurs.

---

## Opcode decoding

The combinational block is a `casex` statement on `op_cur`. The 8051 ISA uses several encoding conventions that the RTL exploits:

### Register-encoded instructions (bits [2:0] = Rn)

Instructions like `ADD A, Rn`, `MOV Rn, #imm`, `INC Rn` encode the register number in the low 3 bits of the opcode. The decoder uses `casex` patterns like `8'b0010_1xxx` to match the whole group, and `op1_c = op_cur[2:0]` passes the register index to the register-bank address logic.

### Indirect addressing (bit 0 = R0/R1)

`@R0` / `@R1` instructions encode the choice in bit 0. The `op1_c[0]` signal selects R0 or R1 in `oc8051_indi_addr`.

### Multi-cycle state transitions

At the bottom of the combinational block, a registered `always` block sets the `state` counter based on the opcode when `state == 2'b00`:

```verilog
`OC8051_LCALL  : state <= 2'b10;   // 2 extra cycles (total 3)
`OC8051_MOVC_DP: state <= 2'b11;   // 3 extra cycles (total 4... but div by state)
`OC8051_MUL    : state <= 2'b11;
`OC8051_DIV    : state <= 2'b11;
// most instructions: no change → state stays 00 → 1 cycle
```

See [Pipeline: the `state` counter](../architecture/pipeline.md#the-state-counter) for the full table.

---

## ALU source selection

`oc8051_alu_src_sel` uses the `src_sel1/2/3` codes to mux among:

| Code | src1 source | Notes |
|---|---|---|
| `SS1_ACC` | Accumulator | Most ALU instructions |
| `SS1_RAM` | RAM read output | Source from internal RAM or SFR |
| `SS1_OP2` | `op2` (immediate byte) | Immediate-mode instructions |
| `SS1_PC` | PC | MOVC @A+PC |
| … | … | |

`src2` is similarly selected from ACC, RAM, `op2`, DPTR, etc.

---

## Branch instruction handling

Branch instructions (`SJMP`, `JZ`, `JNZ`, `JC`, `JNC`, `JB`, `JNB`, `CJNE`, `DJNZ`) use the `eq` input from `oc8051_comp` to conditionally assert `pc_wr`.

`oc8051_comp` compares two values based on `comp_sel`:

| `comp_sel` | Comparison |
|---|---|
| `CSS_AZ` | ACC == 0 (for JZ/JNZ) |
| `CSS_DES` | ALU result == 0 (for CJNE/DJNZ) |
| `CSS_CY` | CY flag (for JC/JNC) |
| `CSS_BIT` | bit value (for JB/JNB/JBC) |

The decoder produces `pc_wr = eq` (or `!eq` for the negated variants), and `pc_sel` points to the relative or absolute target address.

---

## Instruction set overview

The full 8051 ISA has 255 valid opcodes. They fall into these groups:

| Group | Examples | Cycles |
|---|---|---|
| Data move | `MOV`, `PUSH`, `POP`, `XCH` | 1 |
| Arithmetic | `ADD`, `ADDC`, `SUBB`, `INC`, `DEC`, `DA` | 1 |
| Logic | `ANL`, `ORL`, `XRL`, `CLR`, `CPL`, `RL`, `RLC`, `RR`, `RRC`, `SWAP` | 1 |
| Bit operations | `SETB`, `CLR bit`, `MOV C,bit`, `ANL C,bit`, `ORL C,bit` | 1 |
| Branches | `SJMP`, `JZ`, `JNZ`, `JC`, `JNC`, `JB`, `JNB`, `JBC` | 2 |
| Jumps & calls | `AJMP`, `ACALL`, `LJMP`, `LCALL`, `JMP @A+DPTR` | 2 |
| Loop | `DJNZ`, `CJNE` | 2 |
| Return | `RET`, `RETI` | 3 |
| External memory | `MOVX` (4 variants) | 2 |
| Code memory | `MOVC` (2 variants) | 3 |
| Multiply | `MUL AB` | 3 |
| Divide | `DIV AB` | 3 |
| No-op | `NOP` | 1 |
