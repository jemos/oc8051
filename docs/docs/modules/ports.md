# I/O Ports

**Source:** `rtl/verilog/oc8051_ports.v`  
**Enabled by:** `OC8051_PORTS`; each port individually gated by `OC8051_PORT0`–`OC8051_PORT3`

---

## Overview

`oc8051_ports` manages four 8-bit bidirectional I/O ports (P0–P3). Each port has a registered **output latch** (`p_out`) and a combinational **read-back path** (`p_data`) that feeds back into the SFR bus for reads.

---

## Ports interface

| Signal | Dir | Width | Description |
|---|---|---|---|
| `p0_out`–`p3_out` | out | 8 | Registered output latch value driven to external pins |
| `p0_in`–`p3_in` | in | 8 | Sampled pin values from the external world |
| `p0_data`–`p3_data` | out | 8 | Data returned to SFR read bus (see RMW below) |
| `wr_addr` | in | 8 | SFR write address |
| `data_in` | in | 8 | Byte to write |
| `bit_in` | in | 1 | Bit to write (for bit-addressable writes) |
| `wr` | in | 1 | Write enable |
| `wr_bit` | in | 1 | Selects bit-addressable write mode |
| `rmw` | in | 1 | Read-Modify-Write enable |

---

## Output latch

Each port register (`p0_out`, …) is a standard registered SFR. It is written either byte-wide or bit-by-bit:

```verilog
// Byte write
`OC8051_SFR_P0: p0_out <= data_in;

// Bit write
`OC8051_SFR_B_P0: p0_out[wr_addr[2:0]] <= bit_in;
```

On reset all port latches are initialized to `0xFF` (all bits high). This matches the standard 8051 behavior: ports start as inputs because a high output on a quasi-bidirectional port allows the pin to be pulled low by external circuitry.

---

## Read-modify-write (RMW)

The 8051 has a critical property: instructions that **read-modify-write** a port (e.g., `ANL P0, #mask`, `SETB P0.3`, `CLR P1.2`) read from the **output latch**, not from the external pin. This prevents glitches from slow external loads from corrupting the logical state.

The `rmw` signal from the decoder selects the data source:

```verilog
assign p0_data = rmw ? p0_out : p0_in;
```

- `rmw = 1` → `p_data = p_out` (latch) — used by ANL, ORL, XRL, CPL, SETB, CLR, MOV bit on ports
- `rmw = 0` → `p_data = p_in` (pin) — used by MOV A, Px and other pure reads

---

## Reset state

| Port | Reset value of latch |
|---|---|
| P0–P3 | `0xFF` |

The SFR address map for ports:

| Port | SFR address | Bit-address base |
|---|---|---|
| P0 | `0x80` | `0x80` (bits 0x80–0x87) |
| P1 | `0x90` | `0x90` (bits 0x90–0x97) |
| P2 | `0xA0` | `0xA0` (bits 0xA0–0xA7) |
| P3 | `0xB0` | `0xB0` (bits 0xB0–0xB7) |
