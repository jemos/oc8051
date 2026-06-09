# ALU

**Source:** `rtl/verilog/oc8051_alu.v`, `oc8051_multiply.v`, `oc8051_divide.v`

---

## Overview

The ALU is a purely **combinational** block (except for the multiply and divide sub-modules, which are iterative). It receives a 4-bit opcode and three 8-bit source operands, and produces up to two 8-bit results plus three flag outputs.

```
src1, src2, src3 ──┐
srcCy, srcAc      ──┤  oc8051_alu  ├──► des_acc, des1, des2
bit_in            ──┘               └──► desCy, desAc, desOv
```

---

## Operand and result signals

| Signal | Dir | Width | Description |
|---|---|---|---|
| `op_code` | in | 4 | ALU operation select |
| `src1` | in | 8 | Primary operand (usually ACC) |
| `src2` | in | 8 | Secondary operand (register, immediate, or RAM) |
| `src3` | in | 8 | Tertiary operand (PC high byte for MOVC, or 0) |
| `srcCy` | in | 1 | Carry input (from `oc8051_cy_select`) |
| `srcAc` | in | 1 | Auxiliary carry input (PSW.AC, for `DA A`) |
| `bit_in` | in | 1 | Bit operand (from RAM bit-select, for bit instructions) |
| `des_acc` | out | 8 | Result written to ACC |
| `des1` | out | 8 | Result written to the destination operand (RAM / register) |
| `des2` | out | 8 | High byte of 16-bit result (B register for MUL; also SWAP nibbles) |
| `sub_result` | out | 8 | Subtraction result wire (also used by comparator) |
| `desCy` | out | 1 | Carry out → PSW.CY and bit-write bus |
| `desAc` | out | 1 | Auxiliary carry out → PSW.AC |
| `desOv` | out | 1 | Overflow out → PSW.OV |

---

## Operation table

| `op_code` | Define | Operation | Flags updated |
|---|---|---|---|
| `0000` | `ALU_NOP` | Pass `src1` through | None |
| `0001` | `ALU_ADD` | `des_acc = src1 + src2 + srcCy` | CY, AC, OV |
| `0010` | `ALU_SUB` | `des_acc = src1 − src2 − srcCy` | CY, AC, OV |
| `0011` | `ALU_MUL` | `{des2, des_acc} = src1 × src2` (unsigned) | OV, CY=0 |
| `0100` | `ALU_DIV` | `des_acc = src1 ÷ src2` quotient, `des1 = remainder` | OV (div by 0), CY=0 |
| `0101` | `ALU_DA` | BCD decimal adjust of `src1` | CY |
| `0110` | `ALU_NOT` | `des_acc = ~src1`; `desCy = ~srcCy` | — |
| `0111` | `ALU_AND` | `des_acc = src1 & src2`; `desCy = srcCy & bit_in` | — |
| `1000` | `ALU_XOR` | `des_acc = src1 ^ src2`; `desCy = srcCy ^ bit_in` | — |
| `1001` | `ALU_OR` | `des_acc = src1 \| src2`; `desCy = srcCy \| bit_in` | — |
| `1010` | `ALU_RL` | `des_acc = {src1[6:0], src1[7]}`; `desCy = srcCy \| ~bit_in` | — |
| `1011` | `ALU_RLC` | `des_acc = {src1[6:0], srcCy}`; `desCy = src1[7]`; `des2 = SWAP(src1)` | CY |
| `1100` | `ALU_RR` | `des_acc = {src1[0], src1[7:1]}`; `desCy = srcCy & ~bit_in` | — |
| `1101` | `ALU_RRC` | `des_acc = {srcCy, src1[7:1]}`; `desCy = src1[0]` | CY |
| `1110` | `ALU_INC` | `srcCy=0`: 16-bit inc; `srcCy=1`: 16-bit dec | None |
| `1111` | `ALU_XCH` | `srcCy=1`: swap bytes; `srcCy=0`: swap low nibbles | None |

!!! note "Dual-purpose opcodes"
    Several opcodes serve double duty. `ALU_RL` and `ALU_RR` produce `desCy = srcCy | ~bit_in` and `desCy = srcCy & ~bit_in` respectively — these implement `ORL C, /bit` and `ANL C, /bit` (bit complement versions). `ALU_RLC` also produces the nibble-swapped `SWAP A` result in `des2`. `ALU_INC` handles both `INC` (srcCy=0) and `DEC` (srcCy=1), and also `INC DPTR` (16-bit result in `{des2, des1}`).

---

## Carry input selection

The carry fed to the ALU (`srcCy`) is selected by `oc8051_cy_select` based on a 2-bit code from the decoder:

| `cy_sel` | Source |
|---|---|
| `00` | `0` (hardwired zero) |
| `01` | `cy` — PSW carry flag |
| `10` | `bit_out` — bit value from RAM/SFR |
| `11` | `1` (hardwired one) |

---

## ADD/SUB implementation

ADD and SUB use a bit-slice carry structure, not a simple `+` operator. This gives the RTL explicit control over the carry and auxiliary-carry bits:

```
Bits [3:0]:  4-bit add with srcCy input → add4[4] = AC out
Bits [6:4]:  3-bit add with carry from [3:0]
Bit  [7]:    1-bit add → addc[1] = CY out
OV = CY ^ carry_out_of_bit_6
```

SUB is implemented as add with two's-complement borrow: the same carry-slice structure is inverted to produce the borrow chain.

---

## Multiply (`oc8051_multiply`)

Unsigned 8×8 → 16-bit multiplication. Uses an **iterative 4-cycle shift-add** algorithm to reduce area:

Each clock cycle the module processes **2 bits** of `src2` (the multiplier):

```
cycle 0:  partial = src1 × src2[7:6]
cycle 1:  partial = src1 × src2[5:4] + (prev << 2)
cycle 2:  partial = src1 × src2[3:2] + (prev << 2)
cycle 3:  partial = src1 × src2[1:0] + (prev << 2)  → final result
```

The `enable` input from the ALU starts the cycle counter. After 3 clock edges (total 4 cycles as seen by the instruction, since the decoder holds `state` for 3 extra cycles) the result is stable in `des1` (high byte → B register) and `des_acc` (low byte → ACC).

OV is set if the high byte (`des1`) is non-zero.

---

## Divide (`oc8051_divide`)

Unsigned 8÷8 → 8-bit quotient + 8-bit remainder. Also uses a **4-cycle iterative** algorithm computing **2 quotient bits** per cycle using trial subtraction:

```
cycle 0:  compute bits [7:6] of quotient
cycle 1:  compute bits [5:4]
cycle 2:  compute bits [3:2]
cycle 3:  compute bits [1:0] → final quotient and remainder
```

`des2` = quotient (written to ACC), `des1` = remainder (written to B).  
OV = 1 if `src2 == 0` (division by zero); result is undefined in that case.
