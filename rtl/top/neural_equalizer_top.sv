// ============================================================================
// Neural Channel Equalizer — Top Level
// ============================================================================
// Top level wrapper that integrates the 3-layer neural network datapath, 
// input/output interfaces, memory ROMs, and central control FSM.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;
import neural_equalizer_pkg::*;

module neural_equalizer_top (
    input  logic        clk,
    input  logic        rst_n,
    
    // Input Interface
    input  logic        symbol_valid,
    input  logic [15:0] s_in_re,
    input  logic [15:0] s_in_im,
    
    // Output Interface
    output logic [15:0] i_out,
    output logic [15:0] q_out,
    output logic        valid_out
);

    // ------------------------------------------------------------------------
    // INTERNAL SIGNALS
    // ------------------------------------------------------------------------
    
    // Control FSM
    logic window_shift_en;
    logic l1_start, l2_start, l3_start;
    logic l1_done, l2_done, l3_done;
    
    // Input scaled window
    logic [9:0][15:0] scaled_window;
    
    // Data interconnects between layers
    logic [31:0][15:0] l1_out;
    logic [31:0][15:0] l2_out;
    logic [1:0][15:0]  l3_out_dummy;
    
    // ROM Addresses
    logic [8:0] l1_w_addr;
    logic [4:0] l1_b_addr;
    logic [9:0] l2_w_addr;
    logic [4:0] l2_b_addr;
    logic [5:0] l3_w_addr;
    logic [0:0] l3_b_addr;
    
    // ROM Data
    logic [15:0] l1_w_data, l1_b_data;
    logic [15:0] l2_w_data, l2_b_data;
    logic [15:0] l3_w_data, l3_b_data;
    
    // Raw Output from L3
    logic [15:0] l3_i_out, l3_q_out;

    // ------------------------------------------------------------------------
    // MODULE INSTANTIATIONS
    // ------------------------------------------------------------------------

    // 1. Control FSM
    equalizer_fsm u_control_fsm (
        .clk             (clk),
        .rst_n           (rst_n),
        .symbol_valid    (symbol_valid),
        .valid_out       (valid_out),
        .window_shift_en (window_shift_en),
        .layer1_start    (l1_start),
        .layer2_start    (l2_start),
        .layer3_start    (l3_start),
        .layer1_done     (l1_done),
        .layer2_done     (l2_done),
        .layer3_done     (l3_done)
    );

    // 2. Input Interface (incorporating shift reg + scaler)
    input_interface u_input_if (
        .clk           (clk),
        .rst_n         (rst_n),
        .shift_en      (window_shift_en),
        .s_in_re       (s_in_re),
        .s_in_im       (s_in_im),
        .scaled_window (scaled_window)
    );

    // 3. ROM Controller
    rom_controller u_rom_ctrl (
        .clk       (clk),
        .l1_w_addr (l1_w_addr), .l1_b_addr (l1_b_addr),
        .l1_w_data (l1_w_data), .l1_b_data (l1_b_data),
        .l2_w_addr (l2_w_addr), .l2_b_addr (l2_b_addr),
        .l2_w_data (l2_w_data), .l2_b_data (l2_b_data),
        .l3_w_addr (l3_w_addr), .l3_b_addr (l3_b_addr),
        .l3_w_data (l3_w_data), .l3_b_data (l3_b_data)
    );

    // 4. Layers
    
    // Layer 1: 10 -> 32 (ReLU)
    layer1_wrapper u_layer1 (
        .clk          (clk),
        .rst_n        (rst_n),
        .start        (l1_start),
        .inputs       (scaled_window),
        .w_data       (l1_w_data),
        .b_data       (l1_b_data),
        .w_addr       (l1_w_addr),
        .b_addr       (l1_b_addr),
        .outputs      (l1_out),
        .done         (l1_done)
    );

    // Layer 2: 32 -> 32 (ReLU)
    layer2_wrapper u_layer2 (
        .clk          (clk),
        .rst_n        (rst_n),
        .start        (l2_start),
        .inputs       (l1_out),
        .w_data       (l2_w_data),
        .b_data       (l2_b_data),
        .w_addr       (l2_w_addr),
        .b_addr       (l2_b_addr),
        .outputs      (l2_out),
        .done         (l2_done)
    );

    // Layer 3: 32 -> 2 (Linear)
    layer3_wrapper u_layer3 (
        .clk          (clk),
        .rst_n        (rst_n),
        .start        (l3_start),
        .inputs       (l2_out),
        .w_data       (l3_w_data),
        .b_data       (l3_b_data),
        .w_addr       (l3_w_addr),
        .b_addr       (l3_b_addr),
        .i_out        (l3_i_out),
        .q_out        (l3_q_out),
        .done         (l3_done)
    );

    // 5. Output Interface (registering final valid_out)
    output_interface u_output_if (
        .clk       (clk),
        .rst_n     (rst_n),
        .valid_in  (valid_out),   // Connect FSM valid output directly 
        .i_in      (l3_i_out),
        .q_in      (l3_q_out),
        .i_out     (i_out),
        .q_out     (q_out),
        .valid_out ()         
    );

endmodule
