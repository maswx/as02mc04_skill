# KU3P / MT25QU256, one SPIx4 chip. Standalone Vivado batch session.
# backup <serial> <empty-directory>
# write  <serial> <backup-directory> <golden.mcs>
# boot   <serial> <backup-directory>
# Remove only the confirmed endpoint before replacing its SRAM configuration.
lassign $argv action serial directory image
if {$action ni {backup write boot} || ![regexp {^[A-Za-z0-9_-]+$} $serial] || $directory eq ""} {
    error "Expected backup|write|boot JTAG_SERIAL BACKUP_DIRECTORY [golden.mcs]"
}
set directory [file normalize $directory]
set first [file join $directory original.bin]
set second [file join $directory original2.bin]
set afterfile [file join $directory programmed.bin]
set checker [file normalize [file dirname [info script]]/../host/golden.py]
if {$action eq "backup"} {
    file mkdir $directory
    if {[file exists $first] || [file exists $second]} {error "Use a fresh backup directory"}
}
if {$action eq "write"} {
    if {[file tail $image] ne "golden.mcs" || [file exists $afterfile]} {error "Check golden.mcs and output name"}
    set image [file normalize $image]
    puts [exec python3 $checker $image $first $second]
}
open_hw_manager
connect_hw_server -url localhost:3121
set targets [get_hw_targets -quiet */$serial]
if {[llength $targets]!=1} {error "Expected exactly one matching FT232H"}
current_hw_target $targets
open_hw_target
set dev [get_hw_devices -quiet xcku3p_0]
if {[llength $dev]!=1} {error "Expected one xcku3p_0"}
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev
if {[get_property IDCODE_HEX $dev] ne "04A63093"} {error "IDCODE mismatch"}
set status [get_property REGISTER.CONFIG_STATUS $dev]
if {(($status >> 8) & 7) != 1} {error "Not strapped for Master SPI"}
puts "TARGET=$targets IDCODE=04A63093 STATUS=$status"
if {$action eq "boot"} {
    # Vivado 2025.2 can return an empty string even when DONE is HIGH.
    boot_hw_device -timeout 30 $dev
    after 3000
    refresh_hw_device -update_hw_probes false $dev
    set status [get_property REGISTER.CONFIG_STATUS $dev]
    set bootsts [get_property REGISTER.BOOT_STATUS $dev]
    puts "FLASH_BOOT_STATUS=$status DONE=[expr {($status >> 14) & 1}] BOOTSTS=$bootsts"
    if {($status & 0x6011) != 0x6010} {error "Check EOS, DONE and CRC_ERROR"}
    if {($bootsts & 0xff) != 1} {error "Check boot status, fallback and startup errors"}
} else {
    set part [get_cfgmem_parts -of_objects $dev mt25qu256-spi-x1_x2_x4]
    if {[llength $part]!=1} {error "Unknown Flash part"}
    create_hw_cfgmem -hw_device $dev $part
    set mem [current_hw_cfgmem]
    if {$action eq "write"} {
        set_property PROGRAM.FILES [list $image] $mem
        set_property PROGRAM.ADDRESS_RANGE use_file $mem
        if {[get_property PROGRAM.ADDRESS_RANGE $mem] ne "use_file"} {error "Refusing unbounded erase"}
        set_property PROGRAM.ERASE 1 $mem
        set_property PROGRAM.BLANK_CHECK 1 $mem
        set_property PROGRAM.CFG_PROGRAM 1 $mem
        set_property PROGRAM.VERIFY 1 $mem
    }
    create_hw_bitstream -hw_device $dev [get_property PROGRAM.HW_CFGMEM_BITFILE $dev]
    program_hw_devices $dev
    refresh_hw_device -update_hw_probes false $dev
    if {$action eq "backup"} {
        foreach file [list $first $second] {
            readback_hw_cfgmem -format bin -offset 0 -datacount 33554432 -file $file $mem
            if {[file size $file] != 33554432} {error "Incomplete readback"}
        }
        exec cmp $first $second
        puts "BACKUP_MATCH [exec sha256sum $first]"
    } else {
        # Bind the backup to the current card immediately before erasing.
        set sample [file join $directory prewrite.bin]
        readback_hw_cfgmem -format bin -offset 0 -datacount 65536 -file $sample $mem
        if {[file size $sample] != 65536} {error "Incomplete pre-write check"}
        exec cmp -n 65536 $sample $first
        puts "PROGRAM_RANGE=[get_property PROGRAM.ADDRESS_RANGE $mem] FILE=$image"
        program_hw_cfgmem $mem
        puts "PROGRAM_VERIFY_COMPLETE"
        readback_hw_cfgmem -format bin -offset 0 -datacount 33554432 -file $afterfile $mem
        puts [exec python3 $checker $image $first $second --after $afterfile]
    }
}
close_hw_target
disconnect_hw_server
close_hw_manager
