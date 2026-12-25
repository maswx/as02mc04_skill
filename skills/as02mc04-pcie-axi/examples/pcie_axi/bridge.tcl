create_ip -name xdma -vendor xilinx.com -library ip -version 4.2 -module_name pcie_bridge
set_property -dict [list \
    CONFIG.pl_link_cap_max_link_width X8 \
    CONFIG.pl_link_cap_max_link_speed 8.0_GT/s \
    CONFIG.axi_data_width 256_bit CONFIG.axisten_freq 250 \
    CONFIG.xdma_axi_intf_mm AXI_Stream \
    CONFIG.axilite_master_en true CONFIG.axilite_master_scale Kilobytes \
    CONFIG.axilite_master_size 64 CONFIG.axil_master_64bit_en true \
    CONFIG.xdma_pcie_64bit_en true CONFIG.pf0_device_id A004 \
    CONFIG.en_gt_selection true CONFIG.select_quad GTY_Quad_225 \
] [get_ips pcie_bridge]
if {[info exists enable_vpd] && $enable_vpd} {
    set_property CONFIG.cfg_ext_if true [get_ips pcie_bridge]
}
generate_target all [get_ips pcie_bridge]
