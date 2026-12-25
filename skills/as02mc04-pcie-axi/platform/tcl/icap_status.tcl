# ICAPE3 status is asynchronous (PG187 Controller Constraints). Apply a
# one-AXI-cycle datapath budget only at the first stage of each 3-FF chain.
# No clock-group exception: data, CSIB, toggle/ack and later stages stay timed.
foreach signal {avail done err} {
    set first [get_cells [format {loader/%s_sync_reg[0]} $signal]]
    if {[llength $first] != 1 || ![get_property ASYNC_REG $first]} {
        error "ICAPE3 synchronizer missing for $signal"
    }
    set_max_delay 4.000 -datapath_only -from [get_cells loader/config_port] -to [get_pins -of_objects $first -filter {REF_PIN_NAME == D}]
}
