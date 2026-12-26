# Trial build for the PolarFire SoC Icicle Kit: synthesis, place and route, timing.
# No bitstream. Run from this folder, without the GUI:
#
#   libero SCRIPT:build_fit.tcl "SCRIPT_ARGS:athena 40" LOGFILE:build_fit.log
#
# Arguments: build name, clock period in ns. Expects athena-tpu, RV32IMACZ and
# chilliTPU side by side; the project goes to build/<name>_<period>ns beside them.
# An existing project of that name is an error, so no result is overwritten.

if {[llength $::argv] == 1} { set ::argv [split [string trim [lindex $::argv 0]]] }
if {[llength $::argv] != 2} { error "usage: SCRIPT_ARGS:<build> <period_ns>" }
lassign $::argv build period
if {![string is double -strict $period] || $period <= 0} { error "bad clock period '$period'" }

set here    [file dirname [file normalize [info script]]]
set root    [file normalize [file join $here .. .. ..]]
set athena  [file join $root RV32IMACZ]
set tpu     [file join $root chilliTPU]
set run     ${build}_${period}ns
set top     fit_$build
set project [file join $root build $run]
set reports [file join $here reports $run]

# Source files named in a list file, in order, as absolute paths. Only the lines
# that start with rtl/: chilliTPU's list also names its testbench.
proc read_list {list_file base} {
    set out {}
    set fh [open $list_file r]
    foreach line [split [read $fh] "\n"] {
        set f [string trim $line]
        if {![string match "rtl/*" $f]} { continue }
        set path [file join $base $f]
        if {![file isfile $path]} { error "missing source $path" }
        lappend out $path
    }
    close $fh
    return $out
}

# From RV32IMACZ/tools/vivado/otter_common.tcl (otter_prepare_mem), unchanged in
# effect: Test_All.mem is the whole image, bank b holds every eighth word from b.
proc prepare_mem {program dir} {
    file mkdir $dir
    set fh [open $program r]
    set words {}
    foreach line [split [read $fh] "\n"] {
        set w [string trim $line]
        if {$w eq "" || [string match "//*" $w]} { continue }
        lappend words $w
    }
    close $fh
    if {[llength $words] > 16384} { error "$program has [llength $words] words; the memory holds 16384" }
    while {[llength $words] < 16384} { lappend words 00000000 }
    set fh [open [file join $dir Test_All.mem] w]
    puts $fh [join $words "\n"]
    close $fh
    for {set b 0} {$b < 8} {incr b} {
        set bank {}
        for {set i $b} {$i < 16384} {incr i 8} { lappend bank [lindex $words $i] }
        set fh [open [file join $dir Test_All.mem.bank$b.mem] w]
        puts $fh [join $bank "\n"]
        close $fh
    }
}

switch -- $build {
    athena  { set sources [read_list [file join $athena rtl.f] $athena] }
    tpu     { set sources [read_list [file join $tpu tb mt_top files.f] $tpu] }
    soc     {
        set sources [concat [read_list [file join $athena rtl.f] $athena] \
                            [read_list [file join $tpu tb mt_top files.f] $tpu] \
                            [lsort [glob [file join $root athena-tpu rtl *.sv]]]]
    }
    default { error "unknown build '$build' (have: athena, tpu, soc)" }
}
lappend sources [file join $here $top.sv]

if {[file exists $project]} { error "$project already exists; move it away to run again" }
file mkdir [file dirname $project]
puts "FIT: build $build, clock $period ns, Libero [get_libero_version]"

# Part settings from Microchip's icicle-kit-reference-design.
new_project \
    -location $project -name $run -project_description {} \
    -block_mode 0 -standalone_peripheral_initialization 0 \
    -instantiate_in_smartdesign 1 -ondemand_build_dh 1 \
    -use_relative_path 0 -linked_files_root_dir_env {} \
    -hdl {VERILOG} -family {PolarFireSoC} -die {MPFS250T} -package {FCVG484} \
    -speed {STD} -die_voltage {1.05} -part_range {EXT} \
    -adv_options {IO_DEFT_STD:LVCMOS 1.8V} \
    -adv_options {RESTRICTPROBEPINS:1} \
    -adv_options {RESTRICTSPIPINS:0} \
    -adv_options {SYSTEM_CONTROLLER_SUSPEND_MODE:0} \
    -adv_options {TEMPR:EXT} \
    -adv_options {VCCI_1.2_VOLTR:EXT} \
    -adv_options {VCCI_1.5_VOLTR:EXT} \
    -adv_options {VCCI_1.8_VOLTR:EXT} \
    -adv_options {VCCI_2.5_VOLTR:EXT} \
    -adv_options {VCCI_3.3_VOLTR:EXT} \
    -adv_options {VOLTR:EXT}
project_settings -verilog_mode {SYSTEM_VERILOG}

foreach f $sources { create_links -hdl_source $f }
build_design_hierarchy
set_root -module ${top}::work

# Libero leaves out a package that is only used as "dnn_pkg::NAME" and never imported,
# as in chilliTPU, so give synthesis the whole list in its own order. Athena does not
# need this and keeps Libero's order, so that its runs stay comparable.
if {$build ne "athena"} {
    set args {}
    foreach f $sources { lappend args -file $f }
    organize_sources {*}$args -mode new -module ${top}::work -tool synthesis -use_default false
}

# $readmemh looks in the folder synthesis runs in.
if {$build ne "tpu"} {
    prepare_mem [file join $athena board zybo coremark.mem] [file join $project synthesis]
}

set sdc_dir [file join $root build sdc]
file mkdir $sdc_dir
set sdc [file join $sdc_dir $run.sdc]
set fh [open $sdc w]
puts $fh "create_clock -name clk -period $period \[get_ports clk\]"
puts $fh "set_false_path -from \[get_ports rst_n\]"
close $fh
create_links -sdc $sdc
foreach tool {SYNTHESIZE PLACEROUTE VERIFYTIMING} {
    organize_tool_files -tool $tool -file $sdc -module ${top}::work -input_type {constraint}
}

# OTTER_ASIC_SYNTH only skips Athena's power-up initial blocks and simulation checks.
# Without it Synplify stops at the "static int" in REG_FILE.sv line 35.
configure_tool -name {SYNTHESIZE} \
    -params {SYNPLIFY_OPTIONS:set_option -hdl_define -set "SYNTHESIS OTTER_ASIC_SYNTH"}
configure_tool -name {PLACEROUTE} \
    -params {TDPR:true} -params {REPAIR_MIN_DELAY:true} -params {MULTI_PASS_LAYOUT:false}
configure_tool -name {VERIFYTIMING} \
    -params {FORMAT:TEXT} -params {CONSTRAINTS_COVERAGE:1} \
    -params {MAX_PATHS_TIMING:5} -params {MAX_EXPANDED_PATHS_TIMING:5} \
    -params {MAX_TIMING_SLOW_LV_HT:1} -params {MAX_TIMING_SLOW_LV_LT:1} \
    -params {MAX_TIMING_FAST_HV_LT:1} -params {MAX_TIMING_MULTI_CORNER:1} \
    -params {MIN_TIMING_SLOW_LV_HT:1} -params {MIN_TIMING_SLOW_LV_LT:1} \
    -params {MIN_TIMING_FAST_HV_LT:1} -params {MIN_TIMING_MULTI_CORNER:1}

# Copy a report without this computer's name or user folder: the repository is public.
proc copy_clean {from to_dir} {
    set fh [open $from r]; set text [read $fh]; close $fh
    regsub -all -line {(Hostname:).*$} $text {\1 <removed>} text
    set text [string map -nocase [list [info hostname] <host>] $text]
    regsub -all -nocase {[a-z]:[\\/]+Users[\\/]+[^\\/\s"]+} $text {<user-folder>} text
    set fh [open [file join $to_dir [file tail $from]] w]; puts -nonewline $fh $text; close $fh
}

# Copy text reports under 1 MB. Called after every stage, so that a run that fails
# later still leaves what it produced.
proc copy_reports {} {
    global project reports top
    file mkdir $reports
    foreach pattern [list [file join $project synthesis *.srr] \
                          [file join $project designer $top *.rpt] \
                          [file join $project designer $top *timing*.txt] \
                          [file join $project designer $top *resources*]] {
        foreach f [glob -nocomplain -types f $pattern] {
            if {[file size $f] < 1000000} {
                copy_clean $f $reports
            } else {
                puts "FIT: not copied, over 1 MB: [file tail $f]"
            }
        }
    }
}

save_project
foreach tool {SYNTHESIZE PLACEROUTE VERIFYTIMING} {
    puts "FIT: $tool started [clock format [clock seconds]]"
    set failed [catch {run_tool -name $tool} message]
    puts "FIT: $tool [expr {$failed ? "FAILED: $message" : "finished"}] [clock format [clock seconds]]"
    copy_reports
    save_project
    if {$failed} { error "$tool failed: $message" }
}
# Finished is not the same as met: read the slack in the timing reports.
puts "FIT: all three tools finished; reports in board/icicle/reports/$run"
close_project
