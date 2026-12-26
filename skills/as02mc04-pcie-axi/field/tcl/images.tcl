open_checkpoint routed.dcp
set hip [get_cells -hier -filter {REF_NAME == PCIE40E4}]
if {[llength $hip]!=1} {error "expected one PCIe hard block"}
# Stable masw signature in the PCIe hard block, also before Design Switch.
set_property MCAP_FPGA_BITSTREAM_VERSION 32'h6D617377 $hip
foreach {key expected} {
    MCAP_FPGA_BITSTREAM_VERSION 32'h6D617377
    LEGACY_CFG_EXTEND_INTERFACE_ENABLE TRUE
    PF0_PCIE_CAP_NEXTPTR 8'hB0
    PF0_PM_CAP_NEXTPTR 8'h48
    PF0_MSI_CAP_NEXTPTR 8'h70
} {
    set value [get_property $key $hip]
    if {![string equal -nocase $value $expected]} {error "Unexpected $key=$value"}
    puts "CAP_CHECK $key=$value"
}
set_property HD.OVERRIDE_PERSIST FALSE [current_design]
set_property HD.TANDEM_BITSTREAMS Separate [current_design]
write_bitstream -force -no_partial_bitfile masw.bit
if {$base} {
    write_cfgmem -force -format mcs -interface SPIx4 -size 32 -loadbit [list up 0x0 masw_tandem1.bit] -file stage1.mcs
}
set_property HD.TANDEM_BITSTREAMS None [current_design]
write_bitstream -force -cell [get_cells xdma_app_i] update.bit
