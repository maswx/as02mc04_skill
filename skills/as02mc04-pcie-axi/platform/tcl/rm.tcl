# vivado -mode batch -source rm.tcl -tclargs <RTL directory> <output.dcp>
lassign $argv sources output funcsim
set files [lsort [glob -nocomplain -directory $sources *.sv *.v]]
if {![llength $files]} {error "No RTL in $sources"}
read_verilog -sv $files
synth_design -mode out_of_context -top user_top -part xcku3p-ffvb676-2-e -include_dirs $sources
write_checkpoint $output
if {$funcsim ne ""} {write_verilog -mode funcsim $funcsim}
