# Memory Interface & Cache

**Source:** `rtl/verilog/oc8051_memory_interface.v`, `oc8051_icache.v`

---

## Overview

`oc8051_memory_interface` is the most complex module after the decoder. It owns several responsibilities that would be separate stages in a classic pipeline:

- **Program Counter (PC)**: the 16-bit register, increment logic, and branch update
- **Instruction prefetch**: Wishbone transaction management for the instruction bus, 32-bit → 3-byte unpacking
- **Opcode presentation**: feeds `op1_out`, `op2_out`, `op3_out` to the decoder
- **External data bus**: generates Wishbone transactions for `MOVX` and `MOVC`
- **RAM address generation**: selects read/write addresses for the internal RAM from several sources (Rn, `@Ri`, direct, SP, DPTR, …)
- **Interrupt injection**: when `int_vec` is non-zero, replaces the fetched opcode with a synthetic `LCALL <int_vec>`
- **ROM selection**: routes fetches to internal ROM or external Wishbone based on `ea_in`

---

## Stall signals

Two stall outputs affect the decoder:

| Signal | Cause |
|---|---|
| `mem_wait` | `imem_wait OR dmem_wait OR pc_wr_r2` — memory not yet ready, or PC just changed |
| `wait_data` | Asserted by `oc8051_sfr` — SFR read latency stall |

See [Pipeline](../architecture/pipeline.md) for how these interact with the `state` counter.

---

## Instruction prefetch

The instruction bus returns **32 bits** per transaction. The memory interface maintains a 32-bit buffer (`idat_cur`) and a position counter (`op_pos`) that steps through it byte-by-byte:

```
idat_cur[31:24]  →  op1 (opcode)
idat_cur[23:16]  →  op2 (first operand byte)
idat_cur[15: 8]  →  op3 (second operand byte)
```

When `op_pos` reaches the end of the current buffer (or a branch occurs), a new Wishbone transaction is issued (`istb_o`). The 16-bit fetch address (`iadr_o`) is word-aligned to the 32-bit bus width.

`imem_wait` is asserted from the time `istb_o` fires until `iack_i` returns. During this time the decoder sees `mem_wait=1` and freezes.

### Instruction prefetch overlap

`istb_o` is asserted while `state[1]=0` (states 00 and 01), allowing the core to issue a new fetch during the last execution cycle of a multi-cycle instruction. If `iack_i` returns before the fetch is consumed, there is zero-cycle gap between instructions.

---

## Branch handling

When the decoder asserts `pc_wr`, the PC is loaded from `pc_wr_sel` sources:

| `pc_wr_sel` | New PC source |
|---|---|
| `PC_OFFSET` | PC + sign-extended 8-bit offset (`op2`) |
| `PC_ABS11` | 11-bit absolute (AJMP/ACALL) |
| `PC_ABS16` | 16-bit absolute from `{op2, op3}` (LJMP/LCALL) |
| `PC_DPTR` | DPTR (JMP @A+DPTR) |
| `PC_RET` | Stack-popped return address (RET/RETI) |
| `PC_INC` | PC + 1 (normal advance) |

After a branch, `pc_wr_r2` is asserted for **2 cycles** to flush the already-fetched (wrong-path) bytes, giving `mem_wait=1` until the new fetch returns.

---

## External data bus (`MOVX`, `MOVC`)

The `mem_act` signal from the decoder selects the external bus operation:

| `mem_act` | Operation |
|---|---|
| `MAS_DPTR_R` | `MOVX A, @DPTR` — read from external RAM at DPTR |
| `MAS_DPTR_W` | `MOVX @DPTR, A` — write to external RAM at DPTR |
| `MAS_RI_R` | `MOVX A, @Ri` — read from external RAM at Ri |
| `MAS_RI_W` | `MOVX @Ri, A` — write to external RAM at Ri |
| `MAS_CODE` | `MOVC A, @A+DPTR` or `MOVC A, @A+PC` — code fetch |
| `MAS_NO` | No external access |

For `MOVC`, the target address is `A + DPTR` or `A + PC`, computed by the ALU as a 16-bit sum (`{des2, des_acc}`). This address is placed on `iadr_o` as a one-shot Wishbone transaction (`imem_wait` guards the response).

`dmem_wait` is asserted from the time `dstb_o` fires until `dack_i` acknowledges. The data bus and instruction bus are **mutually exclusive**: `istb_o` is suppressed while `dstb_o` is active (`istb_o = (istb || ...) && !dstb_o`).

---

## RAM address generation

The memory interface computes `rd_addr` and `wr_addr` from the `ram_rd_sel` / `ram_wr_sel` codes output by the decoder:

| Code | `rd_addr` source |
|---|---|
| `RRS_RN` | `{0, Rn}` — current register bank member |
| `RRS_I` | `Ri` — indirect via R0 or R1 |
| `RRS_D` | `op2` — direct byte address from instruction |
| `RRS_SP` | SP — stack pointer |
| `RRS_B` | `0xF0` — B register SFR address |
| `RRS_DPTR` | `0x82` — DPL SFR address |
| `RRS_PSW` | `0xD0` — PSW SFR address |
| `RRS_ACC` | `0xE0` — ACC SFR address |

Write address codes mirror this pattern. `rd_ind` and `wr_ind` flags tell the memory router whether this is an indirect access (bypassing the SFR split).

---

## Interrupt injection

When `oc8051_int` asserts a non-zero `int_vec`, the memory interface stalls the current fetch and injects a synthetic two-byte sequence into the opcode stream:

```
op1 = 0x12  (LCALL opcode)
op2 = 0x00  (high byte of vector — always 0x00 for standard vectors)
op3 = int_vec  (low byte: 0x03, 0x0B, 0x13, 0x1B, 0x23, or 0x2B)
```

`int_ack` pulses for one cycle to confirm acceptance. The decoder then executes the injected `LCALL` normally, which pushes PC and jumps to the ISR.

---

## Instruction cache (`oc8051_icache`)

**Enabled by:** `OC8051_CACHE`

When enabled, `oc8051_icache` sits between the memory interface and the external Wishbone instruction bus. It caches 32-bit instruction words by address. On a hit, `iack_i` is returned immediately (no external transaction); on a miss, the request is forwarded to the bus.

The cache is a direct-mapped structure using `oc8051_ram_64x32_dual_bist` (64 entries × 32 bits = 256 bytes). Tag matching compares the upper address bits to detect hits.
