// ============================================================================
// Fixed-Point Defines — iverilog-compatible include file
// ============================================================================
// This file provides the same constants as fixed_point_pkg.sv but using
// `define macros for compatibility with Icarus Verilog.
// For Vivado/VCS, use the proper SystemVerilog package instead.
// ============================================================================

`ifndef FIXED_POINT_DEFINES_VH
`define FIXED_POINT_DEFINES_VH

`define DATA_WIDTH   16
`define ACC_WIDTH    64
`define PROD_WIDTH   32
`define FRAC_BITS    14
`define MAX_VAL      32767
`define MIN_VAL      -32768

`define L1_N_IN      10
`define L1_N_OUT     32
`define L1_USE_RELU  1
`define L1_W_DEPTH   320
`define L1_W_ADDR_W  9
`define L1_B_ADDR_W  5

`define L2_N_IN      32
`define L2_N_OUT     32
`define L2_USE_RELU  1
`define L2_W_DEPTH   1024
`define L2_W_ADDR_W  10
`define L2_B_ADDR_W  5

`define L3_N_IN      32
`define L3_N_OUT     2
`define L3_USE_RELU  0
`define L3_W_DEPTH   64
`define L3_W_ADDR_W  6
`define L3_B_ADDR_W  1

`endif
