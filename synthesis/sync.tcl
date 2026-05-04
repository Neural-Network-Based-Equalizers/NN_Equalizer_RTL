# ################################## #
# ============= Setup ============== #
# ################################## #
set_host_options -max_cores 4

# --- Library (update path to your actual library)
set worst_case "saed90nm_max.db"

lappend search_path "/home/ICer/Downloads/Lib/synopsys/models"
set_app_var target_library [list $worst_case]
set_app_var link_library   "* $target_library"

# --- Work directory
sh rm -rf work
sh mkdir -p work
sh mkdir -p report
sh mkdir -p output
define_design_lib work -path ./work

# --- Top module
set design neural_eq_top

set compile_top_all_paths true

# ################################## #
# ============ Translate =========== #
# ################################## #

# Read all RTL files
analyze -format sverilog -lib work ../rtl/input_window_ctrl.sv
analyze -format sverilog -lib work ../rtl/layer1_compute.sv
analyze -format sverilog -lib work ../rtl/layer2_compute.sv
analyze -format sverilog -lib work ../rtl/layer3_compute.sv
analyze -format sverilog -lib work ../rtl/neural_eq_top.sv

elaborate $design -lib work
current_design $design
check_design

# ################################## #
# =========== Constraints ========== #
# ################################## #
source ./cons/cons.tcl

# ################################## #
# ========== Optimization ========== #
# ################################## #
set_fix_multiple_port_nets -all -buffer_constants
link

compile -map_effort high

# ################################## #
# ============ Reports ============= #
# ################################## #
report_area    -nosplit            > ./report/synth_area.rpt
report_power   -nosplit            > ./report/synth_power.rpt
report_cell                        > ./report/synth_cells.rpt
report_qor                         > ./report/synth_qor.rpt
report_clock                       > ./report/clock.rpt
report_constraint -all_violators   > ./report/violations.rpt
report_timing -max_paths 20        > ./report/synth_timing.rpt
report_resources                   > ./report/synth_resources.rpt

# ################################## #
# ============ Outputs ============= #
# ################################## #
define_name_rules no_case -case_insensitive
change_names -rule no_case -hierarchy
change_names -rule verilog -hierarchy

write_sdc ./output/${design}.sdc
write -hierarchy -format verilog -output ./output/${design}.v
write -f ddc -hierarchy -output ./output/${design}.ddc

exit
