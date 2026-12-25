# Require a completed, routed implementation before programming the board.
set here [file dirname [file normalize [info script]]]
set reports [file normalize $here/../../build/reports]
file mkdir $reports
if {[get_property STATUS [get_runs impl_1]] ne "write_bitstream Complete!"} {
    error "Implementation/bitstream run did not complete"
}
open_run impl_1
report_timing_summary -report_unconstrained -file $reports/timing_summary.rpt
report_route_status -file $reports/route.rpt
report_drc -file $reports/drc.rpt
report_utilization -file $reports/utilization.rpt
set setup [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]
set hold [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]
if {$setup eq "" || $hold eq "" || $setup < 0 || $hold < 0} {
    error "Timing failed: setup=$setup hold=$hold"
}
set errors [get_drc_violations -quiet -filter {SEVERITY == Error}]
if {[llength $errors]} {error "DRC errors: $errors"}
puts "IMPLEMENTATION_PASS setup_ns=$setup hold_ns=$hold reports=$reports"
