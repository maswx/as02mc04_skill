set here [file normalize [file dirname [info script]]/..]
create_project tandem ./project -part xcku3p-ffvb676-2-e
create_ip -name xdma -vendor xilinx.com -library ip -version 4.2 -module_name pcie_bridge
set_property -dict [list \
  CONFIG.pl_link_cap_max_link_width X8 CONFIG.pl_link_cap_max_link_speed 8.0_GT/s \
  CONFIG.axi_data_width 256_bit CONFIG.axisten_freq 250 CONFIG.xdma_axi_intf_mm AXI_Stream \
  CONFIG.axilite_master_en true CONFIG.axilite_master_scale Kilobytes \
  CONFIG.axilite_master_size 64 CONFIG.axil_master_64bit_en true \
  CONFIG.xdma_pcie_64bit_en true CONFIG.pf0_device_id 9048 \
  CONFIG.en_gt_selection true CONFIG.select_quad GTY_Quad_225 \
  CONFIG.mcap_enablement Tandem_PCIe \
] [get_ips pcie_bridge]
puts "MCAP=[get_property CONFIG.mcap_enablement [get_ips pcie_bridge]]"
generate_target all [get_ips pcie_bridge]
source $here/fft.tcl
foreach ip [get_ips] {create_ip_run $ip}
launch_runs pcie_bridge_synth_1 fft1024_synth_1 -jobs 4
wait_on_run pcie_bridge_synth_1
wait_on_run fft1024_synth_1
foreach run {pcie_bridge_synth_1 fft1024_synth_1} {
    if {[get_property STATUS [get_runs $run]] ne "synth_design Complete!"} {
        error "IP synthesis failed for $run"
    }
}
