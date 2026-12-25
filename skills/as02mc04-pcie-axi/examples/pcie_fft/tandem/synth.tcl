set here [file normalize [file dirname [info script]]/..]
set_part xcku3p-ffvb676-2-e
foreach name {pcie_bridge fft1024} {
    set folder project/tandem.srcs/sources_1/ip/$name
    read_ip $folder/$name.xci
}
# Bank 86 contains PERST#. Keep the GPIO LEDs out of the Tandem design.
set pins [open $here/../pcie_axi/constraints/as02mc04.xdc r]
set dst [open pcie.xdc w]
while {[gets $pins line] >= 0} {
    if {[string first {led[} $line] < 0} {puts $dst $line}
}
close $pins
close $dst
read_verilog -sv [glob $here/rtl/*.sv]
read_xdc pcie.xdc
synth_design -top pcie_fft_top -part xcku3p-ffvb676-2-e -verilog_define TANDEM_PCIE -include_dirs $here/tandem
write_checkpoint -force top.dcp
