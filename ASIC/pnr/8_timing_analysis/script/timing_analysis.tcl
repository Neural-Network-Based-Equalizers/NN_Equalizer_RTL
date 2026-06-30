########################################################################
# timing_analysis.tcl
# -----------------------------------------------------------------------
# Purpose : ICC2 Post-Route Timing Analysis for neural_eq_top (45nm)
#           - Opens routed block from Step 7
#           - Runs comprehensive setup + hold timing reports
#           - Reports QoR, constraints, congestion, utilization
#           - Identifies critical paths and violating endpoints
#           - No modifications to the design — read-only analysis
#
# Tool    : Synopsys IC Compiler II  (icc2_shell)
# Run     : cd ASIC/pnr/8_timing_analysis/run
#           icc2_shell -f ../script/timing_analysis.tcl | tee ../log/timing.log
#
# Prereq  : Step 7 (routing.tcl) must be complete.
#           Block neural_eq_top_route must exist in the .dlib.
#
# ICC1 equiv file : pnr45.tcl — timing reports are scattered throughout.
#                  This step consolidates them all post-route.
# Author  : Auto-generated for neural_eq_top PnR flow
########################################################################
set_host_options -max_cores 4
puts "INFO: ================================================"
puts "INFO:  ICC2 Timing Analysis — neural_eq_top (45nm)"
puts "INFO: ================================================"

# ======================================================================
# 1. Variables
# ======================================================================
set design          "neural_eq_top"
set design_lib_path "../../2_design_library/output"
set DLIB            "${design_lib_path}/${design}.dlib"

# ======================================================================
# 2. Open Routed Block
# ======================================================================
sh rm -f ${DLIB}/${design}_route/design.ndm.lock

puts "INFO: Opening routed block..."
open_lib   $DLIB
open_block ${design}_route

copy_block -from_block ${design}_route -to_block ${design}_timing
current_block ${design}_timing

# ======================================================================
# 3. Post-Route Sign-off Timing & QoR Reports
# ======================================================================
puts "INFO: Generating timing reports..."
file mkdir ../report

report_timing -delay_type max -max_paths 20 -nosplit > ../report/timing_setup.rpt
report_timing -delay_type min -max_paths 20 -nosplit > ../report/timing_hold.rpt
report_qor                                           > ../report/timing_qor.rpt
report_constraints -all_violators -nosplit          > ../report/timing_constraints.rpt
report_utilization                                   > ../report/timing_utilization.rpt
report_congestion -nosplit                           > ../report/timing_congestion.rpt

puts "INFO: ================================================"
puts "INFO:  Timing Analysis Complete!"
puts "INFO:  Reports saved to: ../report/"
puts "INFO: ================================================"

exit
