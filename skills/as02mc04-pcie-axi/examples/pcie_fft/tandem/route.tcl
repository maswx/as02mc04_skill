set here [file normalize [file dirname [info script]]/..]
set_param general.maxThreads 8
open_checkpoint top.dcp
if {[get_property HD.TANDEM_BITSTREAMS [current_design]] ne "Separate"} {
    error "XDMA did not enable separate Tandem PCIe bitstreams"
}
# Bank 65 stays in Stage 1 per PG213. PERST# on A9 also needs bank 86.
set reset [get_cells reset_buf]
set_property HD.TANDEM 1 $reset
set p [create_pblock Stage1_perst]
set_property HD.TANDEM_IP_PBLOCK Stage1_Config_IO $p
set site [get_sites -of_objects [get_package_pins A9]]
resize_pblock $p -add [get_sites -of_objects [get_tiles -pu -of_objects [get_tiles -of_objects $site]]]
add_cells_to_pblock $p $reset
opt_design
write_checkpoint -force opt.dcp
place_design
phys_opt_design
write_checkpoint -force placed.dcp
route_design
write_checkpoint -force routed.dcp
source $here/../../platform/tcl/signoff.tcl
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
write_bitstream -force fft.bit
