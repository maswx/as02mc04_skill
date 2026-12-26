# Generate the vendor floorplan in a separate project so the example project
# cannot move constraints out of the build used for the XDMA checkpoint.
set generate_example 1
source [file join [file dirname [info script]] ip.tcl]
