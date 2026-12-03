# Run with gw_sh build_primer25k.tcl. Use paths relative to this script,
# keeping the existing ITCM $readmemh path relative to gowin_prj.
set project_dir [file dirname [file normalize [info script]]]
cd $project_dir
if {[catch {exec python ../tools/prepare_primer25k.py --check 2>@1} result]} {
    puts stderr $result
    error "Fresh, checked firmware is required before synthesis."
}
puts $result
open_project e203_primer25k.gprj
set_option -top_module e203_primer25k_top
set_option -include_path {../rtl/core}
set_option -verilog_std v2001
set_option -output_base_name e203_primer25k
run all
