# KU3P only. The XDMA GUI exposes cfg_ext_if, but not the legacy
# capability enable in single-PF mode. Set the hard block's attributes
# on the linked design without changing any generated IP sources.
set hip [get_cells -hier -filter {REF_NAME == PCIE40E4}]
if {[llength $hip]!=1} {error "Expected a single KU3P PCIe hard block"}
foreach key {PF0_PM_CAP_NEXTPTR PF0_MSI_CAP_NEXTPTR PF0_PCIE_CAP_NEXTPTR LEGACY_CFG_EXTEND_INTERFACE_ENABLE EXTENDED_CFG_EXTEND_INTERFACE_ENABLE} {
    puts "HIP $key=[get_property $key $hip]"
}
set next [get_property PF0_PCIE_CAP_NEXTPTR $hip]
if {![regexp {^(8'[bh]|0x)?0+$} $next]} {error "Occupied PCIe next capability pointer: $next"}
set_property LEGACY_CFG_EXTEND_INTERFACE_ENABLE TRUE $hip
set_property PF0_PCIE_CAP_NEXTPTR 8'hB0 $hip
puts "VPD_HIP next=[get_property PF0_PCIE_CAP_NEXTPTR $hip] legacy=[get_property LEGACY_CFG_EXTEND_INTERFACE_ENABLE $hip]"
