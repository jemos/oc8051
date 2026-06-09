# SFR & Internal RAM

**Source:** `rtl/verilog/oc8051_sfr.v`, `oc8051_ram_top.v`

---

## Role in the system

`oc8051_sfr` is the hub module for the upper half of the internal address space (0x80–0xFF). It:

- Instantiates all programmer-visible registers: ACC, B, SP, DPTR, PSW, and the peripheral SFR modules
- Provides a unified read port (`dat0`) and write port (`dat1`) that the memory interface addresses
- Drives the `wait_data` stall when a write and a read to the same address occur in the same cycle
- Computes the parity bit P in PSW and the comparator wait signal `comp_wait`

`oc8051_ram_top` handles the lower 128 bytes (0x00–0x7F) entirely independently.

---

## Address ports

| Signal | Dir | Description |
|---|---|---|
| `adr0` | in | **Read** address (registered one cycle earlier by `memory_interface`) |
| `adr1` | in | **Write** address |
| `dat0` | out | Read data — **registered output** (1-cycle latency) |
| `dat1` | in | Write data: `des1` from ALU |
| `dat2` | in | Write data: `des2` from ALU (high byte for 16-bit results) |
| `des_acc` | in | ALU result destined for ACC (`des_acc`) |
| `we` | in | Write enable |
| `wr_bit` | in | Bit-addressable write select |
| `bit_in` | in | Bit value to write (from `desCy`) |
| `bit_out` | out | Bit value read from SFR bit address |
| `wr_sfr` | in | 2-bit SFR write destination select (NOP / ACC1 / ACC2 / DPTR) |

---

## Registered read output and `wait_data`

The SFR read output (`dat0`) is clocked on the **rising edge** of `clk`. This means data read in cycle N is available in cycle N+1. The memory interface forwards the read address one cycle early to compensate.

However, when an instruction writes and reads the **same SFR address** in the same cycle (a write-read hazard), the registered output would return the stale pre-write value. `oc8051_sfr` detects this and asserts `wait_data` for one cycle, suppressing the instruction advance and giving the write time to settle.

Hazard cases detected:

1. Write to ACC (`wr_sfr = WRS_ACC1`) while reading ACC
2. Write and read to the same byte-addressable SFR address
3. Write to a bit in an SFR while reading from the same SFR byte
4. Write to PSW via `psw_set` while reading PSW
5. Write to DPTR while reading DPL or DPH

---

## Internal prescaler

`oc8051_sfr` contains a 4-bit prescaler that counts from 0 to 11 (÷12) and asserts `pres_ow` for one cycle on each overflow. This `pres_ow` pulse is the timer clock enable (one tick per 12 system clocks, emulating the original 8051's machine cycle rate) and is also the Mode 0 UART baud rate source.

```verilog
if (prescaler == 4'b1011) begin
    prescaler <= 4'h0;
    pres_ow   <= 1'b1;   // one-cycle strobe every 12 clocks
end
```

---

## Comparator wait (`comp_wait`)

Some branch instructions (JZ, JNZ, JC, JNC, JB, JNB) compare a just-written value. If the instruction writes to ACC or PSW and the comparator needs the new value in the same cycle, `comp_wait` stalls the pipeline for one cycle. This is analogous to `wait_data` but for the compare path.

---

## Internal RAM (`oc8051_ram_top`)

The lower 128 bytes (0x00–0x7F) are implemented in `oc8051_ram_top`, which wraps the actual memory array (`oc8051_ram_256x8_two_bist` or a generic behavioral model). It provides:

- A **read port** (`rd_addr` / `rd_data`) — combinational
- A **write port** (`wr_addr` / `wr_data` / `wr`) — registered on `clk`
- A **bit-read/write** port: individual bit access for bit-addressable instructions targeting 0x20–0x2F

The split between internal RAM and SFR is decided by the `rd_addr[7]` bit: if set, the memory interface routes the read to `oc8051_sfr`; otherwise to `oc8051_ram_top`.

!!! note "Indirect access to upper 128 bytes"
    When `@Ri` is used and Ri ≥ 0x80, the access goes to RAM (not SFR), because `oc8051_memory_interface` forces `rd_ind=1` for indirect reads, bypassing the SFR path. This is the standard 8052 extended-RAM behavior.
