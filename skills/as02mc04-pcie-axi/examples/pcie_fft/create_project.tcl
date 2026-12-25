set here [file dirname [file normalize [info script]]]
set out [file normalize $here/../../build/pcie_fft]
create_project pcie_fft $out -part xcku3p-ffvb676-2-e
create_ip -name xdma -vendor xilinx.com -library ip -version 4.2 -module_name pcie_bridge
set_property -dict [list \
    CONFIG.pl_link_cap_max_link_width X8 CONFIG.pl_link_cap_max_link_speed 8.0_GT/s \
    CONFIG.axi_data_width 256_bit CONFIG.axisten_freq 250 \
    CONFIG.xdma_axi_intf_mm AXI_Stream CONFIG.axilite_master_en false \
    CONFIG.xdma_pcie_64bit_en true CONFIG.pf0_device_id 9048 \
    CONFIG.en_gt_selection true CONFIG.select_quad GTY_Quad_225 \
] [get_ips pcie_bridge]
generate_target all [get_ips pcie_bridge]
source $here/fft.tcl
add_files [glob $here/rtl/*.sv]
add_files -fileset constrs_1 $here/../pcie_axi/constraints/as02mc04.xdc
set_property top pcie_fft_top [current_fileset]
