set src [file normalize [file dirname [info script]]/..]
set_part xcku3p-ffvb676-2-e
read_ip xdma/xdma.srcs/sources_1/ip/pcie_bridge/pcie_bridge.xci
read_verilog -sv [list $src/../platform/rtl/masw_vpd.sv $src/rtl/static.sv]
set pins [open $src/../examples/pcie_axi/constraints/as02mc04.xdc r]
set dst [open pcie.xdc w]
while {[gets $pins line] >= 0} {
    if {[string first {led[} $line] < 0} {puts $dst $line}
}
close $pins
close $dst
read_xdc pcie.xdc
synth_design -top masw_top -part xcku3p-ffvb676-2-e -include_dirs $src/rtl
write_checkpoint -force static.dcp
