// ============================================================================
// ROM Controller / Wrapper
// ============================================================================
// Instantiates all layer weight and bias ROMs to keep the top-level clean.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module rom_controller (
    input  logic        clk,
    
    // Layer 1 ROM Addresses
    input  logic [8:0]  l1_w_addr,
    input  logic [4:0]  l1_b_addr,
    // Layer 1 ROM Data
    output logic [15:0] l1_w_data,
    output logic [15:0] l1_b_data,
    
    // Layer 2 ROM Addresses
    input  logic [9:0]  l2_w_addr,
    input  logic [4:0]  l2_b_addr,
    // Layer 2 ROM Data
    output logic [15:0] l2_w_data,
    output logic [15:0] l2_b_data,

    // Layer 3 ROM Addresses
    input  logic [5:0]  l3_w_addr,
    input  logic [0:0]  l3_b_addr,
    // Layer 3 ROM Data
    output logic [15:0] l3_w_data,
    output logic [15:0] l3_b_data
);

    // Instantiate Layer 1 ROMs
    layer1_weight_rom u_l1_w_rom (
        .clk      (clk),
        .addr     (l1_w_addr),
        .data_out (l1_w_data)
    );
    
    layer1_bias_rom u_l1_b_rom (
        .addr     (l1_b_addr),
        .data_out (l1_b_data)
    );

    // Instantiate Layer 2 ROMs
    layer2_weight_rom u_l2_w_rom (
        .clk      (clk),
        .addr     (l2_w_addr),
        .data_out (l2_w_data)
    );
    
    layer2_bias_rom u_l2_b_rom (
        .addr     (l2_b_addr),
        .data_out (l2_b_data)
    );

    // Instantiate Layer 3 ROMs
    layer3_weight_rom u_l3_w_rom (
        .addr     (l3_w_addr),
        .data_out (l3_w_data)
    );
    
    layer3_bias_rom u_l3_b_rom (
        .addr     (l3_b_addr),
        .data_out (l3_b_data)
    );

endmodule
