# Architecture Overview

## Top-level block diagram

The core exposes two independent Wishbone bus masters — one for instruction fetch (`wbi_*`) and one for external data memory (`wbd_*`) — plus GPIO ports, serial, timer pins, and interrupts.

```mermaid
graph TD
    EXT_ROM["External Program ROM\n―Wishbone slave―"]
    EXT_RAM["External Data RAM\n―Wishbone slave―"]

    CORE(["oc8051_top"])

    P0["P0"] 
    P1["P1"]
    P2["P2"]
    P3["P3"]
    UART["RXD / TXD"]
    TIMERS["T0  T1  T2\nINT0  INT1"]

    EXT_ROM -- "wbi_dat_i[31:0]  wbi_ack_i" --> CORE
    CORE -- "wbi_adr_o[15:0]  wbi_stb_o" --> EXT_ROM

    EXT_RAM -- "wbd_dat_i[7:0]  wbd_ack_i" --> CORE
    CORE -- "wbd_adr_o[15:0]  wbd_dat_o[7:0]  wbd_we_o" --> EXT_RAM

    CORE --- P0
    CORE --- P1
    CORE --- P2
    CORE --- P3
    CORE --- UART
    CORE --- TIMERS
```

!!! note "Instruction bus is 32 bits wide"
    The instruction fetch bus returns 32 bits per transaction. The memory interface unpacks up to three opcode bytes from a single fetch, which is how pipelined prefetch works without a separate byte-wide bus.

---

## Internal module hierarchy

- `oc8051_top` — top-level; instantiates everything below
    - **Execution core**
        - `oc8051_decoder` — instruction decode & multi-cycle control FSM
        - `oc8051_alu` — arithmetic, logic, rotate, DA
            - `oc8051_multiply`
            - `oc8051_divide`
        - `oc8051_alu_src_sel` — operand mux (selects src1/src2/src3)
        - `oc8051_comp` — branch comparator (feeds `eq` back to decoder)
        - `oc8051_cy_select` — carry input mux for ALU
    - **Memory & fetch**
        - `oc8051_memory_interface` — PC, instruction prefetch, write-back, external bus
            - `oc8051_icache` — instruction cache *(optional: `OC8051_CACHE`)*
            - `oc8051_rom` — internal program ROM *(optional: `OC8051_ROM`)*
        - `oc8051_ram_top` — 256-byte internal data RAM
        - `oc8051_sfr` — Special Function Register file
        - `oc8051_indi_addr` — tracks R0/R1 for indirect addressing modes
    - **Programmer registers**
        - `oc8051_acc` — Accumulator
        - `oc8051_b_register` — B register (MUL/DIV operand)
        - `oc8051_psw` — Program Status Word (CY, AC, OV, bank select)
        - `oc8051_sp` — Stack Pointer
        - `oc8051_dptr` — Data Pointer (16-bit)
    - **Peripherals**
        - `oc8051_int` — interrupt controller, 2-level priority
        - `oc8051_uart` — serial UART *(optional: `OC8051_UART`)*
        - `oc8051_tc` — Timer/Counter 0 & 1 *(optional: `OC8051_TC01`)*
        - `oc8051_tc2` — Timer/Counter 2 *(optional: `OC8051_TC2`)*
        - `oc8051_ports` — GPIO P0–P3 *(optional: `OC8051_PORTS`)*

---

## External interfaces

### Instruction fetch bus (`wbi_*`)

| Signal | Dir | Width | Description |
|---|---|---|---|
| `wbi_adr_o` | out | 16 | Word-aligned byte address of next instruction fetch |
| `wbi_dat_i` | in | 32 | Four instruction bytes returned per cycle |
| `wbi_stb_o` | out | 1 | Strobe — valid transaction in progress |
| `wbi_cyc_o` | out | 1 | Bus cycle active (tied to `stb`) |
| `wbi_ack_i` | in | 1 | Slave acknowledges data valid |
| `wbi_err_i` | in | 1 | Bus error |

The 32-bit width means one Wishbone transaction fetches up to four opcode bytes. The memory interface buffers these and presents individual bytes to the decoder as `op1`, `op2`, `op3`.

### External data bus (`wbd_*`)

| Signal | Dir | Width | Description |
|---|---|---|---|
| `wbd_adr_o` | out | 16 | Byte address for `MOVX` external data accesses |
| `wbd_dat_o` | out | 8 | Write data |
| `wbd_dat_i` | in | 8 | Read data |
| `wbd_we_o` | out | 1 | Write enable |
| `wbd_stb_o` | out | 1 | Strobe |
| `wbd_cyc_o` | out | 1 | Cycle (tied to `stb` via `assign wbd_cyc_o = wbd_stb_o`) |
| `wbd_ack_i` | in | 1 | Acknowledge |
| `wbd_err_i` | in | 1 | Error |

Used only by `MOVX` instructions. The address comes from either `@Ri` (8-bit, zero-extended with P2) or `@DPTR` (16-bit).

### Peripheral pins

| Pin(s) | Controlled by | Notes |
|---|---|---|
| `p0_i/o`, `p1_i/o`, `p2_i/o`, `p3_i/o` | `oc8051_ports` | Enabled by `OC8051_PORTS` + per-port defines |
| `rxd_i`, `txd_o` | `oc8051_uart` | Enabled by `OC8051_UART` |
| `t0_i`, `t1_i` | `oc8051_tc` | External counter clock inputs |
| `t2_i`, `t2ex_i` | `oc8051_tc2` | Timer 2 external clock / capture |
| `int0_i`, `int1_i` | `oc8051_int` | External interrupt pins |
| `ea_in` | top-level | When low, forces all fetches to external ROM |

---

## Compile-time configuration

All optional blocks are gated by `define` macros in `rtl/verilog/oc8051_defines.v`. Undefined macros remove the hardware entirely — not just disable it at runtime.

| Define | Effect |
|---|---|
| `OC8051_ROM` | Include internal on-chip program ROM |
| `OC8051_CACHE` | Include the instruction cache (`oc8051_icache`) |
| `OC8051_UART` | Include UART and expose `rxd_i`/`txd_o` |
| `OC8051_TC01` | Include Timer/Counter 0 and 1 |
| `OC8051_TC2` | Include Timer/Counter 2 |
| `OC8051_PORTS` | Include GPIO port logic |
| `OC8051_PORT0`–`OC8051_PORT3` | Per-port enable (requires `OC8051_PORTS`) |
| `OC8051_RAM_GENERIC` | Use generic (simulation-friendly) RAM model |
| `OC8051_BIST` | Add scan chain for built-in self-test |
| `OC8051_SIMULATION` | Enable `$display` messages in simulation |
