# Run in a module-specific directory beside the immutable parent checkpoint.
set src [file normalize [file dirname [info script]]/..]
open_checkpoint ../locked.dcp
read_checkpoint -cell slot user.dcp
source $src/tcl/route.tcl
close_design
pr_verify -full_check ../base.dcp routed.dcp
puts "PR_VERIFY_PASS"
