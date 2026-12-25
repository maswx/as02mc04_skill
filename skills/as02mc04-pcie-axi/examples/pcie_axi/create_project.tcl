# From the skill root, run: source examples/pcie_axi/create_project.tcl
set here [file dirname [file normalize [info script]]]
set root [file normalize $here/../..]
if {[llength [get_projects -quiet]]} {error "Close the current project before creating the example"}
if {![info exists PCIE_AXI_BUILD_DIR]} {set PCIE_AXI_BUILD_DIR $root/build/pcie_axi}
create_project pcie_axi $PCIE_AXI_BUILD_DIR -part xcku3p-ffvb676-2-e
source $here/bridge.tcl
source $here/add_sources.tcl
