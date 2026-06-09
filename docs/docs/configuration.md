# Configuration

All compile-time options live in `rtl/verilog/oc8051_defines.v` as Verilog `` `define `` macros. Commenting a line out removes that block of hardware entirely — there is no runtime enable/disable switch.

---

## Peripheral enables

| Define | Default | Effect when defined |
|---|---|---|
| `OC8051_UART` | **on** | Include UART; expose `rxd_i` / `txd_o` top-level ports |
| `OC8051_TC01` | **on** | Include Timer/Counter 0 & 1; expose `t0_i` / `t1_i` |
| `OC8051_TC2` | **on** | Include Timer/Counter 2; expose `t2_i` / `t2ex_i` |
| `OC8051_PORTS` | **on** | Include GPIO port logic (`oc8051_ports`) |
| `OC8051_PORT0` | **on** | Expose P0 (`p0_i` / `p0_o`); requires `OC8051_PORTS` |
| `OC8051_PORT1` | **on** | Expose P1; requires `OC8051_PORTS` |
| `OC8051_PORT2` | **on** | Expose P2; requires `OC8051_PORTS` |
| `OC8051_PORT3` | **on** | Expose P3; requires `OC8051_PORTS` |

---

## Memory options

| Define | Default | Effect |
|---|---|---|
| `OC8051_ROM` | off | Instantiate the internal on-chip program ROM (`oc8051_rom`). When off, `ea_int` is hardwired to `0` and all fetches go to the external Wishbone bus |
| `OC8051_XILINX_ROM` | **on** | Use a Xilinx-style ROM primitive inside `oc8051_rom` |
| `OC8051_CACHE` | off | Instantiate the instruction cache (`oc8051_icache`) on the external instruction bus path |
| `OC8051_RAM_GENERIC` | **on** | Use a generic behavioral RAM for the internal 256-byte data RAM. Works in simulation and on most FPGAs |
| `OC8051_RAM_XILINX` | off | Use a Xilinx block-RAM primitive instead |
| `OC8051_RAM_VIRTUALSILICON` | off | Use a Virtual Silicon RAM primitive instead |

!!! note "External vs internal ROM"
    When `OC8051_ROM` is not defined (the default for this repo), all program fetches go out the Wishbone instruction bus (`wbi_*`). The `ea_in` top-level pin, when driven low, forces fetches to the external bus even when an internal ROM is present.

---

## Simulation aids

| Define | Effect |
|---|---|
| `OC8051_SIMULATION` | Enable `$display` messages: startup banner, ROM type selection, invalid-instruction warnings |
| `OC8051_SERIAL` | (legacy) Enable a simulation-only serial output path |

---

## BIST

| Define | Effect |
|---|---|
| `OC8051_BIST` | Add scan chain ports (`scanb_rst`, `scanb_clk`, `scanb_si`, `scanb_so`, `scanb_en`) to the top level and to both internal RAM instances |

---

## Reset values

All registers are initialized synchronously on the rising edge of `wb_rst_i`:

| Register | Reset value | Notes |
|---|---|---|
| ACC, B, PSW | `0x00` | |
| SP | `0x07` | Points just below the conventional stack start at 0x08 |
| DPTR (DPH:DPL) | `0x0000` | |
| P0–P3 | `0xFF` | All output latches driven high on reset |
| IP, IE | `0x00` | All interrupts disabled; equal priority |
| TMOD, TCON | `0x00` | Timers stopped |
| TH0, TL0, TH1, TL1 | `0x00` | |
| SCON, SBUF, PCON | `0x00` | |
| T2CON, TH2, TL2, RCAP2H, RCAP2L | `0x00` | |
