set here [file dirname [file normalize [info script]]]
source $here/create_project.tcl
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property STATUS [get_runs synth_1]] ne "synth_design Complete!"} {
    error "PCIe FFT synthesis failed"
}
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property STATUS [get_runs impl_1]] ne "write_bitstream Complete!"} {
    error "PCIe FFT implementation failed"
}
open_run impl_1
cd $out
source $here/../../platform/tcl/signoff.tcl
puts "BITSTREAM=$out/pcie_fft.runs/impl_1/pcie_fft_top.bit"
