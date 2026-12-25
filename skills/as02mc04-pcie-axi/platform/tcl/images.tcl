# Emit the full, SPI-bootable image only from the base checkpoint.
lassign $argv checkpoint name
open_checkpoint $checkpoint
if {[get_property HD.RECONFIGURABLE [get_cells slot]] != 1} {error "Missing RP"}
if {$name eq "add"} {
    set hip [get_cells -hier -filter {REF_NAME == PCIE40E4}]
    if {[llength $hip] != 1} {error "Expected one PCIE40E4"}
    foreach {key expected} {
        LEGACY_CFG_EXTEND_INTERFACE_ENABLE TRUE
        PF0_PCIE_CAP_NEXTPTR 8'hB0
        PF0_PM_CAP_NEXTPTR 8'h48
        PF0_MSI_CAP_NEXTPTR 8'h70
    } {
        set value [get_property $key $hip]
        if {![string equal -nocase $value $expected]} {error "$key is $value, expected $expected"}
        puts "VPD_CHECK $key=$value"
    }
    # Compression and per-frame CRC are mutually exclusive. Keep full-image
    # CRC enabled and use per-frame CRC for all subsequent partial transfers.
    set_property BITSTREAM.GENERAL.PERFRAMECRC NO [current_design]
    set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
    write_bitstream -no_partial_bitfile boot.bit
    write_cfgmem -format mcs -interface SPIx4 -size 32 -loadbit [list up 0x0 boot.bit] -file golden.mcs
}
set_property BITSTREAM.GENERAL.COMPRESS FALSE [current_design]
set_property BITSTREAM.GENERAL.PERFRAMECRC YES [current_design]
write_bitstream -cell slot -bin_file ${name}.bit
if {![file exists ${name}.bin]} {error "Missing partial binary"}
puts "IMAGE_PASS $name"
