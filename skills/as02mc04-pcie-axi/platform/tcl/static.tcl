# Synthesize the platform with an explicit black-box boundary for the user slot.
set src [file normalize [file dirname [info script]]/..]
set id [lindex $argv 0]
if {![regexp {^[0-9a-f]{32}$} $id]} {error "Expected 128-bit shell id"}
set part xcku3p-ffvb676-2-e
set_part $part
read_ip core/core.srcs/sources_1/ip/pcie_bridge/pcie_bridge.xci
read_verilog -sv [glob $src/rtl/*.sv]
read_xdc $src/../examples/pcie_axi/constraints/as02mc04.xdc
synth_design -top platform_top -part $part -generic "SHELL_ID=128'h$id"
write_checkpoint top.dcp
