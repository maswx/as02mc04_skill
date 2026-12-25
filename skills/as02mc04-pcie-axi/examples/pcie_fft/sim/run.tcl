set here [file dirname [file normalize [info script]]]
create_project -force fft_sim ./project -part xcku3p-ffvb676-2-e
source $here/../fft.tcl
add_files $here/../rtl/fft_stream.sv
add_files -fileset sim_1 $here/tb_fft_stream.sv
set_property top tb_fft_stream [get_filesets sim_1]
set_property xsim.simulate.runtime all [get_filesets sim_1]
set work ./project/fft_sim.sim/sim_1/behav/xsim
file mkdir $work
file copy -force input.hex fractional.hex $work
launch_simulation
close_sim
