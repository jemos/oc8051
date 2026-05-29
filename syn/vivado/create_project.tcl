# Vivado build script for OC8051 on Spartan Edge Accelerator Board
# Target  : Xilinx Spartan-7 XC7S15-1FTGB196C
# Vivado  : 2022.2+
#
# Usage (from this directory):
#   vivado -mode batch -source create_project.tcl
#
# Outputs:
#   oc8051_sea/oc8051_sea.runs/impl_1/oc8051_sea_top.bit

set script_dir [file dirname [file normalize [info script]]]
set rtl_dir    [file normalize "$script_dir/../../rtl/verilog"]
set part       "xc7s15ftgb196-1"
set top        "oc8051_sea_top"
set proj_name  "oc8051_sea"
set proj_dir   "$script_dir/$proj_name"

# ─── Create project ───────────────────────────────────────────────────────────
create_project $proj_name $proj_dir -part $part -force
set_property target_language   Verilog [current_project]
set_property simulator_language Verilog [current_project]

# ─── RTL sources ─────────────────────────────────────────────────────────────
# Core RTL (everything except the old syn/src Xilinx-specific files)
set rtl_files [glob "$rtl_dir/*.v"]

# Remove files not needed / not compatible with Vivado from the list:
#   oc8051_alu_test.v  – simulation-only ALU test harness
set rtl_files [lsearch -all -inline -not $rtl_files "*oc8051_alu_test.v"]

add_files -fileset sources_1 $rtl_files

# Vivado-specific wrappers (top-level, ROM, RAM) and missing library modules
add_files -fileset sources_1 [list \
    "$script_dir/oc8051_sea_top.v" \
    "$script_dir/oc8051_wb_rom.v"  \
    "$script_dir/oc8051_wb_ram.v"  \
    "$script_dir/generic_dpram.v"  \
]

# Tell Vivado where to find `include files (defines, timescale)
set_property include_dirs $rtl_dir [current_fileset]

# ─── Constraints ─────────────────────────────────────────────────────────────
add_files -fileset constrs_1 "$script_dir/oc8051_sea.xdc"

# ─── Top module ──────────────────────────────────────────────────────────────
set_property top $top [current_fileset]
update_compile_order -fileset sources_1

# ─── Synthesis ───────────────────────────────────────────────────────────────
puts "INFO: Starting synthesis..."
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} {
    error "ERROR: Synthesis failed. Check $proj_dir/$proj_name.runs/synth_1/runme.log"
}
puts "INFO: Synthesis complete."

# ─── Implementation + bitstream ───────────────────────────────────────────────
puts "INFO: Starting implementation..."
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    error "ERROR: Implementation failed. Check $proj_dir/$proj_name.runs/impl_1/runme.log"
}

set bit_file "$proj_dir/${proj_name}.runs/impl_1/${top}.bit"
puts "INFO: Build complete."
puts "INFO: Bitstream : $bit_file"
puts ""
puts "To program the board:"
puts "  open_hw_manager"
puts "  connect_hw_server"
puts "  open_hw_target"
puts "  program_hw_devices -bitfile \{$bit_file\} \[get_hw_devices\]"
