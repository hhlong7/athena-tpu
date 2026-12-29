# The board build: icicle_top (Athena + chilliTPU + loader) down to a bitstream.
# Run from this folder, without the GUI:
#
#   libero SCRIPT:build_board.tcl "SCRIPT_ARGS:build"   LOGFILE:build_board.log
#   libero SCRIPT:build_board.tcl "SCRIPT_ARGS:program" LOGFILE:program_board.log
#
#   build    synthesis, place and route, timing; then, only if timing is met, the
#            bitstream, also exported as a FlashPro Express job
#   program  write the bitstream of a finished build into the connected kit. Only
#            the FPGA fabric and its start-up data (sNVM) are written, not the boot
#            memory (eNVM) or the eMMC.
#
# The clock is CLK_MHZ in icicle_clock_pkg.sv and nowhere else. Expects athena-tpu,
# RV32IMACZ and chilliTPU side by side. The project, the reports and the .job file are
# called <version>_<n>MHz; the project goes to build/ beside the three folders. An
# existing project, report folder or .job of that name is an error, so nothing is
# overwritten. The project links to the source files: only the .job stays what it was
# when they change.

if {[llength $::argv] == 1} { set ::argv [split [string trim [lindex $::argv 0]]] }
if {[llength $::argv] != 1 || [lindex $::argv 0] ni {build program}} { error "usage: SCRIPT_ARGS:build or SCRIPT_ARGS:program" }
set action [lindex $::argv 0]

set here    [file dirname [file normalize [info script]]]
set root    [file normalize [file join $here .. .. ..]]
set athena  [file join $root RV32IMACZ]
set tpu     [file join $root chilliTPU]
set top     icicle_top
# "board" was the first version, without tpu_dma and mem_arb.
set version dma
# Long's kit is the older one, with engineering silicon. Newer kits have MPFS250T.
set die     MPFS250T_ES

set fh [open [file join $here icicle_clock_pkg.sv] r]; set text [read $fh]; close $fh
if {![regexp {CLK_MHZ\s*=\s*(\d+)\s*;} $text -> mhz]} { error "no CLK_MHZ in icicle_clock_pkg.sv" }
if {$mhz < 10 || $mhz > 200} { error "CLK_MHZ is $mhz; expected 10 to 200" }

set run     ${version}_${mhz}MHz
set project [file join $root build $run]
set reports [file join $here reports $run]
set job     [file join $root build jobs $run.job]

if {$action eq "program"} {
    open_project -file [file join $project $run.prjx]
    run_tool -name {PROGRAMDEVICE}
    close_project
    puts "BOARD: programmed with $run"
    return
}

# Source files named in a list file, in order. Only the lines that start with rtl/.
proc read_list {list_file base} {
    set out {}
    set fh [open $list_file r]
    foreach line [split [read $fh] "\n"] {
        set f [string trim $line]
        if {[string match "rtl/*" $f]} { lappend out [file join $base $f] }
    }
    close $fh
    return $out
}

set sources [concat \
    [read_list [file join $athena rtl.f] $athena] \
    [read_list [file join $tpu tb mt_top files.f] $tpu]]
foreach f {axil_master axi4_master axi_sram mem_arb tpu_dma athena_tpu_soc soc_loader} {
    lappend sources [file join $here .. .. rtl $f.sv]
}
lappend sources [file join $athena board uart.sv] \
    [file join $here icicle_clock_pkg.sv] [file join $here icicle_top.sv]
set sources [lmap f $sources { file normalize $f }]
foreach f $sources { if {![file isfile $f]} { error "missing source $f" } }

foreach f [list $project $reports $job] {
    if {[file exists $f]} { error "$f already exists; move it away to run again" }
}
file mkdir [file dirname $project]
puts "BOARD: $die, clock $mhz MHz, Libero [get_libero_version]"

# Part settings from Microchip's icicle-kit-reference-design.
new_project \
    -location $project -name $run -project_description {} \
    -block_mode 0 -standalone_peripheral_initialization 0 \
    -instantiate_in_smartdesign 1 -ondemand_build_dh 1 \
    -use_relative_path 0 -linked_files_root_dir_env {} \
    -hdl {VERILOG} -family {PolarFireSoC} -die $die -package {FCVG484} \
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

# The PLL: 50 MHz from the board in, CLK_MHZ out. The other settings are defaults.
create_and_configure_core -download_core -core_vlnv {Actel:SgCore:PF_CCC:*} \
    -component_name {icicle_pll} -params [list \
    "PLL_IN_FREQ_0:50" "GL0_0_IS_USED:true" "GL0_0_FABCLK_USED:true" "GL0_0_OUT_FREQ:$mhz" \
    "GL1_0_IS_USED:false" "PLL_EXPORT_PWRDWN:false"]
# Says when the FPGA has finished starting up.
create_and_configure_core -download_core -core_vlnv {Microsemi:SgCore:PFSOC_INIT_MONITOR:*} \
    -component_name {icicle_init} -params { }

foreach f $sources { create_links -hdl_source $f }
set pdc [file join $here icicle.pdc]
create_links -io_pdc $pdc
build_design_hierarchy
set_root -module ${top}::work

# The clock constraints come from the PLL's own settings.
derive_constraints_sdc
set derived [file join $project constraint ${top}_derived_constraints.sdc]
foreach tool {SYNTHESIZE PLACEROUTE VERIFYTIMING} {
    set files [list -file $derived]
    if {$tool eq "PLACEROUTE"} { lappend files -file $pdc }
    organize_tool_files -tool $tool {*}$files -module ${top}::work -input_type {constraint}
}
set fh [open $derived r]; set text [read $fh]; close $fh
if {![regexp {create_generated_clock[^\n]*} $text pll_clock]} { error "no PLL clock in $derived" }
# Find a wrong clock here, not after hours of place and route.
set mul 1; set div 1
regexp -- {-multiply_by (\d+)} $pll_clock -> mul
regexp -- {-divide_by (\d+)} $pll_clock -> div
if {abs(50.0 * $mul / $div - $mhz) > 0.001} { error "the PLL gives [expr {50.0 * $mul / $div}] MHz, not $mhz" }
puts "BOARD: PLL constraint is 50 MHz * $mul / $div"

# Libero leaves out a package that is only used as "dnn_pkg::NAME" and never imported,
# as in chilliTPU, so give synthesis the whole list in its own order. The list must
# then name the generated cores too.
set args {}
foreach core {icicle_pll icicle_init} {
    set dir [file join $project component work $core]
    foreach f [concat [glob [file join $dir ${core}_0 *.v]] [list [file join $dir $core.v]]] { lappend args -file $f }
}
foreach f $sources { lappend args -file $f }
organize_sources {*}$args -mode new -module ${top}::work -tool synthesis -use_default false

# OTTER_ASIC_SYNTH leaves out Athena's power-up values and simulation checks.
# OTTER_NO_MEM_INIT leaves its memories empty: the loader fills them, so the
# bitstream needs no memory contents.
configure_tool -name {SYNTHESIZE} \
    -params {SYNPLIFY_OPTIONS:set_option -hdl_define -set "SYNTHESIS OTTER_ASIC_SYNTH OTTER_NO_MEM_INIT"}
configure_tool -name {PLACEROUTE} \
    -params {TDPR:true} -params {REPAIR_MIN_DELAY:true} -params {MULTI_PASS_LAYOUT:false}
# The multi-corner reports cover all three corners, so no report for each corner alone.
configure_tool -name {VERIFYTIMING} \
    -params {FORMAT:TEXT} -params {CONSTRAINTS_COVERAGE:1} \
    -params {MAX_PATHS_TIMING:5} -params {MAX_EXPANDED_PATHS_TIMING:5} \
    -params {MAX_TIMING_SLOW_LV_HT:0} -params {MAX_TIMING_SLOW_LV_LT:0} \
    -params {MAX_TIMING_FAST_HV_LT:0} -params {MAX_TIMING_MULTI_CORNER:1} \
    -params {MIN_TIMING_SLOW_LV_HT:0} -params {MIN_TIMING_SLOW_LV_LT:0} \
    -params {MIN_TIMING_FAST_HV_LT:0} -params {MIN_TIMING_MULTI_CORNER:1}

# Copy a report without this computer's name or user folder: the repository is public.
proc copy_clean {from to_dir} {
    set fh [open $from r]; set text [read $fh]; close $fh
    regsub -all -line {(Hostname:).*$} $text {\1 <removed>} text
    set text [string map -nocase [list [info hostname] <host>] $text]
    regsub -all -nocase {[a-z]:[\\/]+Users[\\/]+[^\\/\s"]+} $text {<user-folder>} text
    set fh [open [file join $to_dir [file tail $from]] w]; puts -nonewline $fh $text; close $fh
}
proc copy_reports {} {
    global project reports top
    file mkdir $reports
    foreach pattern [list [file join $project synthesis *.srr] \
                          [file join $project constraint *derived*.sdc] \
                          [file join $project designer $top *.rpt] \
                          [file join $project designer $top *timing*.txt] \
                          [file join $project designer $top *resources*]] {
        foreach f [glob -nocomplain -types f $pattern] {
            if {[file size $f] < 1000000} { copy_clean $f $reports }
        }
    }
}
proc stage {tool} {
    puts "BOARD: $tool started [clock format [clock seconds]]"
    set failed [catch {run_tool -name $tool} message]
    puts "BOARD: $tool [expr {$failed ? "FAILED: $message" : "finished"}] [clock format [clock seconds]]"
    copy_reports
    save_project
    if {$failed} { error "$tool failed: $message" }
}

# Timing is met when the clock has the period asked for and neither violation report
# lists a path.
proc check_timing {} {
    global project top mhz
    set dir [file join $project designer $top]
    foreach kind {max min} {
        set fh [open [file join $dir ${top}_${kind}_timing_violations_multi_corner.txt] r]
        set text [read $fh]; close $fh
        if {[regexp {Slack \(ns\):\s+(-?[\d.]+)} $text -> slack]} { error "timing NOT met at $mhz MHz: $kind delay slack $slack ns" }
        if {![regexp {No Path} $text]} { error "cannot read the $kind delay violation report" }
    }
    set fh [open [file join $dir ${top}_max_timing_multi_corner.txt] r]
    set text [read $fh]; close $fh
    set want [expr {1000.0 / $mhz}]
    foreach {- period} [regexp -all -inline {Required Period \(ns\):\s+([\d.]+)} $text] {
        if {abs($period - $want) < 0.01} { puts "BOARD: timing met, clock period $period ns"; return }
    }
    error "no clock with a period of $want ns in the timing report: the PLL is not constrained as asked"
}

save_project
foreach tool {SYNTHESIZE PLACEROUTE VERIFYTIMING} { stage $tool }
check_timing
stage GENERATEPROGRAMMINGDATA

file mkdir [file dirname $job]
export_prog_job -job_file_name $run -export_dir [file dirname $job] \
    -bitstream_file_type {TRUSTED_FACILITY} -bitstream_file_components {FABRIC} \
    -zeroization_likenew_action 0 -zeroization_unrecoverable_action 0 \
    -program_design 1 -program_spi_flash 0 -include_plaintext_passkey 0 \
    -design_bitstream_format {PPD} -prog_optional_procedures {} \
    -skip_recommended_procedures {} -sanitize_snvm 0 -sanitize_envm 0
save_project
close_project
puts "BOARD: bitstream ready: $job"
