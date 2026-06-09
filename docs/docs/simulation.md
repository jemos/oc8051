# Simulation

The project uses **Cadence NC-Verilog** (also called Incisive). All commands run from `sim/rtl_sim/run/`.

---

## Quick start

```csh
cd sim/rtl_sim/run

# Run the full test suite (internal ROM tests + external ROM tests)
./run
```

The `run` script compiles sources, elaborates the design, then iterates over every test in two passes: one with programs loaded from internal ROM and one with external ROM. Results are saved to `sim/rtl_sim/out/`.

---

## Step-by-step

```csh
cd sim/rtl_sim/run

# 1. Generate NC-Verilog argument files from the makefile description
ncprep -f make

# 2. Compile all Verilog sources
ncvlog -NOCOPYRIGHT -f ncvlog.args

# 3. Elaborate (build the design hierarchy and link)
ncelab -NOTIMINGCHECKS -NOCOPYRIGHT -f ncelab.args

# 4. Simulate
ncsim -NOCOPYRIGHT -f ncsim.args
```

`ncelab -NOTIMINGCHECKS` skips timing annotation checks, which are not meaningful for RTL-level simulation.

---

## Running a single test

Each test has a `.in` file in `bench/in/`. To run one test in isolation:

```csh
# Copy the test stimulus to the testbench input file
cp bench/in/<test_name>.in bench/in/oc8051_rom.in

# Simulate
ncsim -NOCOPYRIGHT -f ncsim.args > ../out/ncsim.out

# Check result
tail -5 ../out/ncsim.out
```

A passing run ends with the word **Passed** somewhere in the last 5 lines of the output file.

---

## Available tests

### Internal ROM tests

| Test | Description |
|---|---|
| `testall` | Full regression, exercises most instructions |
| `lcall` | Long call / return |
| `r_bank` | Register bank switching |
| `test_xram` | External RAM read/write via `MOVX` |
| `xrom_test` | Code execution from external ROM |
| `div16u` | 16-bit unsigned division routine |
| `interrupt_test` | Interrupt entry, priority, nesting, RETI |
| `timer_test` | Timer 0 & 1 overflow and modes |
| `counter_test` | External counter input (T0/T1 pins) |
| `timer2_test` | Timer 2 auto-reload and capture |
| `serial_test` | UART transmit and receive |
| `negcnt` | Negative counter (arithmetic check) |
| `gcd` | Greatest common divisor |
| `int2bin` | Integer to binary conversion |
| `cast` | Type casting arithmetic |
| `divmul` | Division and multiplication |
| `fib` | Fibonacci sequence |
| `sort` | Bubble sort |
| `sqroot` | Integer square root |
| `xram` | Extended RAM exerciser |

### External ROM tests

The same set minus `timer_test`, `counter_test`, and `timer2_test` (which depend on internal timer peripherals and are not run in the external ROM configuration).

---

## Output logs

| File | Contents |
|---|---|
| `sim/rtl_sim/out/ncprep.out` | ncprep stdout |
| `sim/rtl_sim/out/ncvlog.out` | Compiler output |
| `sim/rtl_sim/out/ncelab.out` | Elaborator output |
| `sim/rtl_sim/out/<test>.out` | Per-test simulation log (internal ROM) |
| `sim/rtl_sim/out/x_<test>.out` | Per-test simulation log (external ROM) |

---

## Simulation defines

To enable `$display` messages in the RTL (startup banner and diagnostics), uncomment in `oc8051_defines.v`:

```verilog
`define OC8051_SIMULATION
```
