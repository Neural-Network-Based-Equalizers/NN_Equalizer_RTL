// =============================================================================
// File        : rom_macros.sv
// Project     : Neural Network Equalizer — ASIC PnR Hardened
// Author      : Hazem Yasser Mahmoud Mohamed
// Description : Black-box ROM wrapper modules for all weight and bias memories.
//
//               The logic inside "synthesis translate_off / translate_on" is
//               purely for functional simulation. Synthesis tools (DC, Genus)
//               will treat each module as an unresolved Black Box, allowing
//               the ASIC backend team to substitute foundry SRAM/ROM macros
//               during physical implementation.
//
//               Each module presents a 1-cycle synchronous read port:
//                   addr presented at clock T  →  dout valid at clock T+1.
//
//               ROM inventory:
//                 L1_W_ROM_MACRO   : 128 × 48-bit  (Layer 1 weights)
//                 L1_b_ROM_MACRO   :  32 × 16-bit  (Layer 1 biases)
//                 L2A_W_ROM_MACRO  : 192 × 48-bit  (Layer 2 bank-A weights)
//                 L2B_W_ROM_MACRO  : 192 × 48-bit  (Layer 2 bank-B weights)
//                 L2_b_ROM_MACRO   :  32 × 16-bit  (Layer 2 biases)
//                 L3A_W_ROM_MACRO  :  12 × 48-bit  (Layer 3 bank-A weights)
//                 L3B_W_ROM_MACRO  :  12 × 48-bit  (Layer 3 bank-B weights)
//                 L3_b_ROM_MACRO   :   2 × 16-bit  (Layer 3 biases)
// =============================================================================
`timescale 1ns / 1ps

// -----------------------------------------------------------------------------
// Layer 1 — Weight ROM  (128 entries × 48-bit)
// -----------------------------------------------------------------------------
module L1_W_ROM_MACRO (
    input  logic        clk,
    input  logic [6:0]  addr,   // 0 .. 127
    output logic [47:0] dout
);
// synthesis translate_off
    logic [47:0] mem_array [0:127];
    initial $readmemh("hex_files/L1_W.hex", mem_array);
    always_ff @(posedge clk) dout <= mem_array[addr];
// synthesis translate_on
endmodule

// -----------------------------------------------------------------------------
// Layer 1 — Bias ROM  (32 entries × 16-bit signed)
// -----------------------------------------------------------------------------
module L1_b_ROM_MACRO (
    input  logic        clk,
    input  logic [4:0]  addr,   // 0 .. 31
    output logic signed [15:0] dout
);
// synthesis translate_off
    logic signed [15:0] mem_array [0:31];
    initial $readmemh("hex_files/L1_b.hex", mem_array);
    always_ff @(posedge clk) dout <= mem_array[addr];
// synthesis translate_on
endmodule

// -----------------------------------------------------------------------------
// Layer 2 — Weight ROM Bank A  (192 entries × 48-bit)
// -----------------------------------------------------------------------------
module L2A_W_ROM_MACRO (
    input  logic        clk,
    input  logic [7:0]  addr,   // 0 .. 191
    output logic [47:0] dout
);
// synthesis translate_off
    logic [47:0] mem_array [0:191];
    initial $readmemh("hex_files/L2A_W.hex", mem_array);
    always_ff @(posedge clk) dout <= mem_array[addr];
// synthesis translate_on
endmodule

// -----------------------------------------------------------------------------
// Layer 2 — Weight ROM Bank B  (192 entries × 48-bit)
// -----------------------------------------------------------------------------
module L2B_W_ROM_MACRO (
    input  logic        clk,
    input  logic [7:0]  addr,   // 0 .. 191
    output logic [47:0] dout
);
// synthesis translate_off
    logic [47:0] mem_array [0:191];
    initial $readmemh("hex_files/L2B_W.hex", mem_array);
    always_ff @(posedge clk) dout <= mem_array[addr];
// synthesis translate_on
endmodule

// -----------------------------------------------------------------------------
// Layer 2 — Bias ROM  (32 entries × 16-bit signed)
// -----------------------------------------------------------------------------
module L2_b_ROM_MACRO (
    input  logic        clk,
    input  logic [4:0]  addr,   // 0 .. 31
    output logic signed [15:0] dout
);
// synthesis translate_off
    logic signed [15:0] mem_array [0:31];
    initial $readmemh("hex_files/L2_b.hex", mem_array);
    always_ff @(posedge clk) dout <= mem_array[addr];
// synthesis translate_on
endmodule

// -----------------------------------------------------------------------------
// Layer 3 — Weight ROM Bank A  (12 entries × 48-bit)
// -----------------------------------------------------------------------------
module L3A_W_ROM_MACRO (
    input  logic        clk,
    input  logic [3:0]  addr,   // 0 .. 11
    output logic [47:0] dout
);
// synthesis translate_off
    logic [47:0] mem_array [0:11];
    initial $readmemh("hex_files/L3A_W.hex", mem_array);
    always_ff @(posedge clk) dout <= mem_array[addr];
// synthesis translate_on
endmodule

// -----------------------------------------------------------------------------
// Layer 3 — Weight ROM Bank B  (12 entries × 48-bit)
// -----------------------------------------------------------------------------
module L3B_W_ROM_MACRO (
    input  logic        clk,
    input  logic [3:0]  addr,   // 0 .. 11
    output logic [47:0] dout
);
// synthesis translate_off
    logic [47:0] mem_array [0:11];
    initial $readmemh("hex_files/L3B_W.hex", mem_array);
    always_ff @(posedge clk) dout <= mem_array[addr];
// synthesis translate_on
endmodule

// -----------------------------------------------------------------------------
// Layer 3 — Bias ROM  (2 entries × 16-bit signed)
// -----------------------------------------------------------------------------
module L3_b_ROM_MACRO (
    input  logic        clk,
    input  logic [0:0]  addr,   // 0 .. 1
    output logic signed [15:0] dout
);
// synthesis translate_off
    logic signed [15:0] mem_array [0:1];
    initial $readmemh("hex_files/L3_b.hex", mem_array);
    always_ff @(posedge clk) dout <= mem_array[addr];
// synthesis translate_on
endmodule
