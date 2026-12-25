set here [file dirname [file normalize [info script]]]
add_files [list $here/rtl/axi_lite_regs.sv $here/rtl/pcie_axi_top.sv]
add_files -fileset constrs_1 $here/constraints/as02mc04.xdc
set_property top pcie_axi_top [current_fileset]
set_property target_language Verilog [current_project]
update_compile_order -fileset sources_1
