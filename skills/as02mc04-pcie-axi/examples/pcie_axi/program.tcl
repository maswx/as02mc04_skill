# Volatile SRAM programming only. Remove the confirmed PCIe endpoint first.
# Set JTAG_SERIAL before sourcing. BITSTREAM optionally overrides the build path.
set here [file dirname [file normalize [info script]]]
if {![info exists JTAG_SERIAL] || ![regexp {^[A-Za-z0-9_-]+$} $JTAG_SERIAL]} {
    error "Set JTAG_SERIAL to the exact cable serial before sourcing program.tcl"
}
if {[info exists BITSTREAM]} {
    set program_file [file normalize $BITSTREAM]
} else {
    set project_dir [file normalize $here/../../build/pcie_axi]
    if {[info exists PCIE_AXI_BUILD_DIR]} {set project_dir [file normalize $PCIE_AXI_BUILD_DIR]}
    set program_file [file join $project_dir pcie_axi.runs impl_1 pcie_axi_top.bit]
}
if {![file isfile $program_file]} {error "Bitstream does not exist: $program_file"}
open_hw_manager
connect_hw_server
set targets [get_hw_targets -quiet */$JTAG_SERIAL]
if {[llength $targets]!=1} {error "Expected exactly one JTAG cable with serial $JTAG_SERIAL"}
current_hw_target $targets
open_hw_target
set devices [get_hw_devices -quiet xcku3p_0]
if {[llength $devices]!=1} {error "Expected exactly one xcku3p_0 on the selected cable"}
current_hw_device $devices
set_property PROGRAM.FILE $program_file $devices
program_hw_devices $devices
refresh_hw_device $devices
puts "PROGRAMMED=$program_file"
