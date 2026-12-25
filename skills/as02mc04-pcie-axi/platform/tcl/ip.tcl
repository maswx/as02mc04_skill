# Generate the same XDMA endpoint as the standalone BAR example.
set src [file normalize [file dirname [info script]]/..]
create_project core ./core -part xcku3p-ffvb676-2-e
set_property target_language Verilog [current_project]
set enable_vpd 1
source $src/../examples/pcie_axi/bridge.tcl
create_ip_run [get_ips pcie_bridge]
launch_runs pcie_bridge_synth_1 -jobs 4
wait_on_run pcie_bridge_synth_1
if {[get_property STATUS [get_runs pcie_bridge_synth_1]] ne "synth_design Complete!"} {
    error "XDMA synthesis failed"
}
close_project
