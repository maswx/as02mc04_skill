# Source from the initialized workspace root after endpoint removal.
# For other build locations, set BITSTREAM to the matching boot.bit first.
set platform_dir [file normalize [file dirname [info script]]/..]
if {![info exists BITSTREAM]} {set BITSTREAM $platform_dir/../build/dfx/add/boot.bit}
if {[file tail $BITSTREAM] ne "boot.bit"} {error "Expected full DFX boot.bit"}
source $platform_dir/../examples/pcie_axi/program.tcl
