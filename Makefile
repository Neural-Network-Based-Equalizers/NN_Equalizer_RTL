# =============================================================================
# Makefile — Neural Network Equalizer RTL Verification
# =============================================================================
# Build pipeline:
#   prep     → converts .txt weight files to .hex (01_prep_hex.py)
#   genrom   → converts .hex files to rom_data_pkg.sv (hex2sv.py)  [NEW]
#   compile  → iverilog compilation (depends on genrom)
#   sim      → vvp simulation
#   verify   → plot results (02_verify.py)
#   wave     → open waveform in surfer
# =============================================================================

RTL_SRC  = rtl/*.sv
TB_SRC   = tb/tb_neural_eq_top.sv
SIM_OUT  = sim_data/sim.vvp
VCD_OUT  = sim_data/debug.vcd
UNIT_DIR = sim_data/unit

UNIT_TB_INPUT  = tb/tb_input_window_ctrl.sv
UNIT_TB_L1     = tb/tb_layer1_compute.sv
UNIT_TB_L2     = tb/tb_layer2_compute.sv
UNIT_TB_L3     = tb/tb_layer3_compute.sv

# rom_data_pkg.sv is auto-generated — list it explicitly so it compiles first
ROM_PKG = rtl/rom_data_pkg.sv

all: prep genrom compile sim unit verify #wave

# ---------------------------------------------------------------------------
# Step 1: Convert raw .txt weight files → .hex files
# ---------------------------------------------------------------------------
prep:
	@echo "==> [1/4] Restructuring TXT to HEX for Quad-MAC..."
	cd scripts && python3 01_prep_hex.py

# ---------------------------------------------------------------------------
# Step 2: Convert .hex files → SystemVerilog localparam package
#         Generates rtl/rom_data_pkg.sv (DO NOT version-control this file)
# ---------------------------------------------------------------------------
genrom: prep
	@echo "==> [2/4] Generating rom_data_pkg.sv from hex files..."
	python3 scripts/hex2sv.py

# ---------------------------------------------------------------------------
# Step 3: Compile all RTL + testbench
#         rom_data_pkg.sv listed first so the package is elaborated before
#         the modules that import it.
# ---------------------------------------------------------------------------
compile: genrom
	@echo "==> [3/4] Compiling SystemVerilog..."
	iverilog -g2012 -o $(SIM_OUT) $(TB_SRC) \
	    rtl/rom_data_pkg.sv \
	    rtl/rom_macros.sv \
	    rtl/input_window_ctrl.sv \
	    rtl/layer1_compute.sv \
	    rtl/layer2_compute.sv \
	    rtl/layer3_compute.sv \
	    rtl/neural_eq_top.sv

sim: compile
	@echo "==> [4/4] Running Simulation..."
	vvp $(SIM_OUT)

verify:
	@echo "==> Plotting Results..."
	cd scripts && python3 02_verify.py	# do 03_verify.py if you want to plot the stimuli

wave:
	surfer $(VCD_OUT) &

# ---------------------------------------------------------------------------
# Unit tests — each depends on genrom so rom_data_pkg.sv is always fresh
# ---------------------------------------------------------------------------
unit: prep genrom unit-input unit-l1 unit-l2 unit-l3
	@echo "All unit tests passed."

unit-input:
	@echo "==> UNIT: input_window_ctrl"
	@mkdir -p $(UNIT_DIR)
	iverilog -g2012 -o $(UNIT_DIR)/tb_input_window_ctrl.vvp $(UNIT_TB_INPUT) rtl/input_window_ctrl.sv
	bash -o pipefail -c 'vvp $(UNIT_DIR)/tb_input_window_ctrl.vvp | tee $(UNIT_DIR)/tb_input_window_ctrl.log'

unit-l1: genrom
	@echo "==> UNIT: layer1_compute"
	@mkdir -p $(UNIT_DIR)
	iverilog -g2012 -o $(UNIT_DIR)/tb_layer1_compute.vvp $(UNIT_TB_L1) $(ROM_PKG) rtl/rom_macros.sv rtl/layer1_compute.sv
	bash -o pipefail -c 'vvp $(UNIT_DIR)/tb_layer1_compute.vvp | tee $(UNIT_DIR)/tb_layer1_compute.log'

unit-l2: genrom
	@echo "==> UNIT: layer2_compute"
	@mkdir -p $(UNIT_DIR)
	iverilog -g2012 -o $(UNIT_DIR)/tb_layer2_compute.vvp $(UNIT_TB_L2) $(ROM_PKG) rtl/rom_macros.sv rtl/layer2_compute.sv
	bash -o pipefail -c 'vvp $(UNIT_DIR)/tb_layer2_compute.vvp | tee $(UNIT_DIR)/tb_layer2_compute.log'

unit-l3: genrom
	@echo "==> UNIT: layer3_compute"
	@mkdir -p $(UNIT_DIR)
	iverilog -g2012 -o $(UNIT_DIR)/tb_layer3_compute.vvp $(UNIT_TB_L3) $(ROM_PKG) rtl/rom_macros.sv rtl/layer3_compute.sv
	bash -o pipefail -c 'vvp $(UNIT_DIR)/tb_layer3_compute.vvp | tee $(UNIT_DIR)/tb_layer3_compute.log'

clean-debug:
	@echo "==> Cleaning debug artifacts from sim_data"
	rm -f sim_data/tb_*.vvp sim_data/test_*.vvp sim_data/tb_*.vcd sim_data/*trace*.txt
	rm -f sim_data/test_full.vvp sim_data/test_l3_diag.vvp sim_data/test_simple_l3.vvp
	rm -f sim_data/tb_full.vvp sim_data/tb_full_wire.vvp sim_data/tb_full_final.vvp
	@echo "Debug cleanup complete."

clean:
	rm -rf hex_files/*.hex rtl/rom_data_pkg.sv sim_data/sim.vvp sim_data/dump.vcd sim_data/rtl_output.txt $(UNIT_DIR)
	@echo "Cleanup Complete."
