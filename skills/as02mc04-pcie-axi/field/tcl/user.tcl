set src [file normalize [file dirname [info script]]/..]
lassign $argv input output define
set files [lsort [glob -nocomplain -directory $input *.sv *.v]]
if {![llength $files]} {error "no RTL in $input"}
read_verilog -sv $files
set opts {}
if {$define ne ""} {lappend opts -verilog_define $define}
synth_design -mode out_of_context -part xcku3p-ffvb676-2-e -top user_top -include_dirs [list $src/rtl $input] {*}$opts
write_checkpoint -force $output
