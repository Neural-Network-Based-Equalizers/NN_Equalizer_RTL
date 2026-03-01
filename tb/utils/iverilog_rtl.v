// ============================================================================
// iverilog-compatible build file — includes all testable RTL modules
// ============================================================================
// This file re-defines the modules without using SV package imports,
// for compatibility with Icarus Verilog. The real RTL uses packages.
// ============================================================================
`timescale 1ns/1ps

`ifndef FIXED_POINT_DEFINES_VH
`define FIXED_POINT_DEFINES_VH
`define DATA_WIDTH   16
`define ACC_WIDTH    64
`define PROD_WIDTH   32
`define FRAC_BITS    14
`define MAX_VAL      32767
`define MIN_VAL      -32768
`endif

// ═══════════════════════════════════════════════════════════════════════════
// saturate_unit
// ═══════════════════════════════════════════════════════════════════════════
module saturate_unit (
    input  wire signed [63:0] data_in,
    output reg  signed [15:0] data_out
);
    always @(*) begin
        if (data_in > 64'sd32767)
            data_out = 16'sd32767;
        else if (data_in < -64'sd32768)
            data_out = -16'sd32768;
        else
            data_out = data_in[15:0];
    end
endmodule

// ═══════════════════════════════════════════════════════════════════════════
// relu_activation
// ═══════════════════════════════════════════════════════════════════════════
module relu_activation (
    input  wire signed [63:0] data_in,
    input  wire               use_relu,
    output reg  signed [63:0] data_out
);
    always @(*) begin
        if (use_relu && data_in[63])
            data_out = 64'd0;
        else
            data_out = data_in;
    end
endmodule

// ═══════════════════════════════════════════════════════════════════════════
// mac_unit
// ═══════════════════════════════════════════════════════════════════════════
module mac_unit (
    input  wire                clk,
    input  wire                rst_n,
    input  wire signed [15:0]  a_in,
    input  wire signed [15:0]  b_in,
    input  wire                acc_clear,
    input  wire                acc_en,
    output wire signed [63:0]  acc_out
);
    wire signed [31:0] product;
    wire signed [63:0] ext_prod;
    wire signed [63:0] feedback;
    wire signed [63:0] sum;
    reg  signed [63:0] acc_reg;

    // Explicitly widen to 32-bit BEFORE multiply to prevent 16-bit overflow
    wire signed [31:0] a_wide, b_wide;
    assign a_wide   = {{16{a_in[15]}}, a_in};
    assign b_wide   = {{16{b_in[15]}}, b_in};
    assign product  = a_wide * b_wide;
    assign ext_prod = {{32{product[31]}}, product};
    assign feedback = acc_clear ? 64'sd0 : acc_reg;
    assign sum      = ext_prod + feedback;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            acc_reg <= 64'd0;
        else if (acc_en)
            acc_reg <= sum;
    end

    assign acc_out = acc_reg;
endmodule

// ═══════════════════════════════════════════════════════════════════════════
// neuron_compute
// ═══════════════════════════════════════════════════════════════════════════
module neuron_compute (
    input  wire                clk,
    input  wire                rst_n,
    input  wire signed [15:0]  a_in,
    input  wire signed [15:0]  b_in,
    input  wire                acc_clear,
    input  wire                acc_en,
    input  wire signed [15:0]  bias,
    input  wire                use_relu,
    output wire signed [63:0]  acc_out,
    output wire signed [15:0]  neuron_out
);
    wire signed [63:0] shifted;
    wire signed [63:0] bias_ext;
    wire signed [63:0] biased;
    wire signed [63:0] activated;

    mac_unit u_mac (
        .clk       (clk),
        .rst_n     (rst_n),
        .a_in      (a_in),
        .b_in      (b_in),
        .acc_clear (acc_clear),
        .acc_en    (acc_en),
        .acc_out   (acc_out)
    );

    assign shifted  = acc_out >>> 14;
    assign bias_ext = {{48{bias[15]}}, bias};
    assign biased   = shifted + bias_ext;

    relu_activation u_relu (
        .data_in  (biased),
        .use_relu (use_relu),
        .data_out (activated)
    );

    saturate_unit u_sat (
        .data_in  (activated),
        .data_out (neuron_out)
    );
endmodule

// ═══════════════════════════════════════════════════════════════════════════
// dense_layer (parameterized — uses Verilog-2001 parameters)
// ═══════════════════════════════════════════════════════════════════════════
module dense_layer #(
    parameter N_IN      = 10,
    parameter N_OUT     = 32,
    parameter USE_RELU  = 1,
    parameter W_ADDR_W  = 9,
    parameter B_ADDR_W  = 5
)(
    input  wire                clk,
    input  wire                rst_n,
    input  wire                start,
    output wire                layer_done,

    // Inputs stored as flat array for iverilog: inputs_flat[N_IN*16-1:0]
    input  wire [N_IN*16-1:0]  inputs_flat,

    // Weight ROM
    output reg  [W_ADDR_W-1:0] w_addr,
    input  wire signed [15:0]  w_data,

    // Bias ROM
    output reg  [B_ADDR_W-1:0] b_addr,
    input  wire signed [15:0]  b_data,

    // Outputs as flat array
    output reg  [N_OUT*16-1:0] outputs_flat
);

    // FSM states
    localparam S_IDLE       = 2'b00;
    localparam S_MAC_LOOP   = 2'b01;
    localparam S_POST_WRITE = 2'b10;

    reg [1:0] state, next_state;

    // Counter widths
    localparam INPUT_IDX_W  = $clog2(N_IN);
    localparam NEURON_IDX_W = $clog2(N_OUT > 1 ? N_OUT : 2);

    reg [INPUT_IDX_W-1:0]   input_idx;
    reg [NEURON_IDX_W-1:0]  neuron_idx;

    // Neuron compute signals
    reg  signed [15:0]  nc_a_in;
    reg  signed [15:0]  nc_b_in;
    reg                 nc_acc_clear;
    reg                 nc_acc_en;
    reg  signed [15:0]  nc_bias;
    wire signed [63:0]  nc_acc_out;
    wire signed [15:0]  nc_neuron_out;

    neuron_compute u_neuron (
        .clk        (clk),
        .rst_n      (rst_n),
        .a_in       (nc_a_in),
        .b_in       (nc_b_in),
        .acc_clear  (nc_acc_clear),
        .acc_en     (nc_acc_en),
        .bias       (nc_bias),
        .use_relu   (USE_RELU[0]),
        .acc_out    (nc_acc_out),
        .neuron_out (nc_neuron_out)
    );

    // FSM state register
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= next_state;
    end

    // FSM next state
    always @(*) begin
        next_state = state;
        case (state)
            S_IDLE:
                if (start) next_state = S_MAC_LOOP;
            S_MAC_LOOP:
                if (input_idx == N_IN - 1) next_state = S_POST_WRITE;
            S_POST_WRITE:
                if (neuron_idx == N_OUT - 1) next_state = S_IDLE;
                else next_state = S_MAC_LOOP;
            default: next_state = S_IDLE;
        endcase
    end

    // Counters
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            input_idx  <= 0;
            neuron_idx <= 0;
        end else begin
            case (state)
                S_IDLE: begin
                    input_idx  <= 0;
                    neuron_idx <= 0;
                end
                S_MAC_LOOP: begin
                    if (input_idx == N_IN - 1)
                        input_idx <= 0;
                    else
                        input_idx <= input_idx + 1;
                end
                S_POST_WRITE: begin
                    input_idx  <= 0;
                    neuron_idx <= neuron_idx + 1;
                end
                default: begin
                    input_idx  <= 0;
                    neuron_idx <= 0;
                end
            endcase
        end
    end

    // Extract input from flat bus
    wire signed [15:0] current_input;
    assign current_input = inputs_flat[input_idx*16 +: 16];

    // Datapath mux & ROM addresses
    always @(*) begin
        nc_a_in      = 16'sd0;
        nc_b_in      = 16'sd0;
        nc_acc_clear = 1'b0;
        nc_acc_en    = 1'b0;
        nc_bias      = 16'sd0;
        w_addr       = 0;
        b_addr       = 0;

        case (state)
            S_MAC_LOOP: begin
                nc_a_in      = current_input;
                w_addr       = input_idx * N_OUT + neuron_idx;
                nc_b_in      = w_data;
                nc_acc_clear = (input_idx == 0);
                nc_acc_en    = 1'b1;
            end
            S_POST_WRITE: begin
                b_addr  = neuron_idx;
                nc_bias = b_data;
            end
            default: begin end
        endcase
    end

    // Output register bank (flat)
    integer k;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            outputs_flat <= 0;
        end else if (state == S_POST_WRITE) begin
            outputs_flat[neuron_idx*16 +: 16] <= nc_neuron_out;
        end
    end

    assign layer_done = (state == S_POST_WRITE) && (neuron_idx == N_OUT - 1);

endmodule
