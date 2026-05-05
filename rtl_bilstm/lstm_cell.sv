`timescale 1ns / 1ps
// =============================================================================
//  LSTM CELL — Parameterized, Q1.14 fixed-point
//  Icarus-compatible version using 1D array ports.
// =============================================================================
module lstm_cell #(
    parameter INPUT_SIZE  = 2,
    parameter HIDDEN_SIZE = 35
)(
    input  wire clk,
    input  wire rst_n,
    input  wire clear_state,

    input  wire start,
    output reg  done,

    output wire [6:0] x_addr,
    input  wire signed [15:0] x_data,

    output wire signed [15:0] h_out [0:HIDDEN_SIZE-1],

    input  wire signed [15:0] w_rom  [0:INPUT_SIZE*4*HIDDEN_SIZE-1],
    input  wire signed [15:0] rw_rom [0:HIDDEN_SIZE*4*HIDDEN_SIZE-1],
    input  wire signed [15:0] b_rom  [0:4*HIDDEN_SIZE-1],

    input  wire signed [15:0] sigmoid_lut [0:511],
    input  wire signed [15:0] tanh_lut    [0:511]
);

    localparam GATES     = 4 * HIDDEN_SIZE;
    localparam FRAC_BITS = 14;

    localparam S_IDLE     = 3'd0;
    localparam S_MAC_W    = 3'd1;
    localparam S_MAC_RW   = 3'd2;
    localparam S_BIAS     = 3'd3;
    localparam S_ACT_LOAD = 3'd4;
    localparam S_ACT_EXEC = 3'd5;
    localparam S_DONE     = 3'd6;

    reg [2:0] state;
    reg [6:0] k_cnt;
    reg [5:0] u_cnt;

    reg signed [47:0] acc [0:GATES-1];
    reg signed [31:0] z_val [0:GATES-1];
    reg signed [15:0] c_reg [0:HIDDEN_SIZE-1];
    reg signed [15:0] h_reg [0:HIDDEN_SIZE-1];

    assign x_addr = k_cnt;

    genvar gi;
    generate
        for (gi = 0; gi < HIDDEN_SIZE; gi = gi + 1) begin : h_assign
            assign h_out[gi] = h_reg[gi];
        end
    endgenerate

    function signed [15:0] sat16(input signed [47:0] v);
        begin
            if (v > 48'sd32767)        sat16 = 16'sd32767;
            else if (v < -48'sd32768)  sat16 = -16'sd32768;
            else                        sat16 = v[15:0];
        end
    endfunction

    function [8:0] get_lut_idx(input signed [15:0] val);
        reg signed [18:0] sh;
        reg [27:0] prod;
        begin
            sh = val + 19'sd131072;
            if (sh < 0)            get_lut_idx = 9'd0;
            else if (sh > 262143)  get_lut_idx = 9'd511;
            else begin
                prod = sh[17:0] * 18'd511;
                get_lut_idx = prod[26:18];
            end
        end
    endfunction

    reg signed [15:0] r_zi, r_zf, r_zg, r_zo, r_cprev;
    wire [8:0] idx_i, idx_f, idx_g, idx_o, idx_c;
    wire signed [15:0] gate_i, gate_f, gate_g, gate_o;
    wire signed [31:0] fc_prod, ig_prod, oh_prod;
    wire signed [15:0] c_new_val, tanh_c, h_new_val;

    assign idx_i = get_lut_idx(r_zi);
    assign idx_f = get_lut_idx(r_zf);
    assign idx_g = get_lut_idx(r_zg);
    assign idx_o = get_lut_idx(r_zo);

    assign gate_i = sigmoid_lut[idx_i];
    assign gate_f = sigmoid_lut[idx_f];
    assign gate_g = tanh_lut[idx_g];
    assign gate_o = sigmoid_lut[idx_o];

    assign fc_prod   = ($signed(gate_f) * $signed(r_cprev)) >>> FRAC_BITS;
    assign ig_prod   = ($signed(gate_i) * $signed(gate_g))  >>> FRAC_BITS;
    assign c_new_val = sat16($signed(fc_prod) + $signed(ig_prod));

    assign idx_c     = get_lut_idx(c_new_val);
    assign tanh_c    = tanh_lut[idx_c];
    assign oh_prod   = ($signed(gate_o) * $signed(tanh_c)) >>> FRAC_BITS;
    assign h_new_val = sat16(oh_prod);

    integer g;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_IDLE; k_cnt <= 0; u_cnt <= 0; done <= 0;
            r_zi <= 0; r_zf <= 0; r_zg <= 0; r_zo <= 0; r_cprev <= 0;
            // Removed massive loops for acc/z_val reset to speed up simulation
        end else begin
            if (clear_state) begin
                for (g = 0; g < HIDDEN_SIZE; g = g + 1) begin c_reg[g] <= 0; h_reg[g] <= 0; end
            end

            case (state)
                S_IDLE: begin
                    done <= 0;
                    if (start) begin
                        state <= S_MAC_W; k_cnt <= 0;
                        for (g = 0; g < GATES; g = g + 1) acc[g] <= 0;
                    end
                end

                S_MAC_W: begin
                    for (g = 0; g < GATES; g = g + 1)
                        acc[g] <= acc[g] + $signed(x_data) * $signed(w_rom[k_cnt * GATES + g]);
                    if (k_cnt == INPUT_SIZE - 1) begin state <= S_MAC_RW; k_cnt <= 0; end
                    else k_cnt <= k_cnt + 1;
                end

                S_MAC_RW: begin
                    for (g = 0; g < GATES; g = g + 1)
                        acc[g] <= acc[g] + $signed(h_reg[k_cnt]) * $signed(rw_rom[k_cnt * GATES + g]);
                    if (k_cnt == HIDDEN_SIZE - 1) begin state <= S_BIAS; k_cnt <= 0; end
                    else k_cnt <= k_cnt + 1;
                end

                S_BIAS: begin
                    for (g = 0; g < GATES; g = g + 1)
                        z_val[g] <= (acc[g] >>> FRAC_BITS) + $signed(b_rom[g]);
                    state <= S_ACT_LOAD; u_cnt <= 0;
                end

                S_ACT_LOAD: begin
                    r_zi <= sat16(z_val[u_cnt]);
                    r_zf <= sat16(z_val[HIDDEN_SIZE + u_cnt]);
                    r_zg <= sat16(z_val[2*HIDDEN_SIZE + u_cnt]);
                    r_zo <= sat16(z_val[3*HIDDEN_SIZE + u_cnt]);
                    r_cprev <= c_reg[u_cnt];
                    state <= S_ACT_EXEC;
                end

                S_ACT_EXEC: begin
                    c_reg[u_cnt] <= c_new_val; h_reg[u_cnt] <= h_new_val;
                    if (u_cnt == HIDDEN_SIZE - 1) state <= S_DONE;
                    else begin u_cnt <= u_cnt + 1; state <= S_ACT_LOAD; end
                end

                S_DONE: begin done <= 1; state <= S_IDLE; end
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
