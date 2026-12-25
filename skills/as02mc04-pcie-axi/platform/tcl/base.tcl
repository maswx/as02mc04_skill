# Initial configuration. Keep all clocks, I/O, PCIe and the ICAP outside slot.
set src [file normalize [file dirname [info script]]/..]
open_checkpoint top.dcp
source $src/tcl/vpd_cap.tcl
set_property HD.RECONFIGURABLE true [get_cells slot]
read_checkpoint -cell slot add/user.dcp
create_pblock pblock_slot
add_cells_to_pblock [get_pblocks pblock_slot] [get_cells slot]
resize_pblock [get_pblocks pblock_slot] -add {CLOCKREGION_X2Y2:CLOCKREGION_X2Y2}
set_property SNAPPING_MODE ON [get_pblocks pblock_slot]
set_property BITSTREAM.GENERAL.PERFRAMECRC YES [current_design]
set_property BITSTREAM.GENERAL.COMPRESS FALSE [current_design]
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
set_property BITSTREAM.CONFIG.SPI_32BIT_ADDR YES [current_design]
set_property BITSTREAM.CONFIG.CONFIGRATE 51.0 [current_design]
source $src/tcl/icap_status.tcl
write_checkpoint linked.dcp
source $src/tcl/route.tcl
write_checkpoint base.dcp
update_design -cells slot -black_box
lock_design -level routing
write_checkpoint locked.dcp
