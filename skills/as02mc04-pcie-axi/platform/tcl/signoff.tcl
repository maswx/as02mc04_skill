report_timing_summary -report_unconstrained -file timing.rpt
report_utilization -hierarchical -file utilization.rpt
report_route_status -file route.rpt
report_drc -file drc.rpt
set setup [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]
set hold [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]
if {$setup eq "" || $hold eq "" || $setup < 0 || $hold < 0} {
    error "Timing failed: setup=$setup hold=$hold"
}
if {[llength [get_drc_violations -quiet -filter {SEVERITY == Error}]]} {error "DRC errors"}
puts "ROUTE_PASS setup_ns=$setup hold_ns=$hold"
