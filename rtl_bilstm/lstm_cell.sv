`timescale 1ns / 1ps
// =============================================================================
//  LSTM CELL — Parameterized, Q1.14 fixed-point
//  Matches C++ golden model bit-exactly:
//    - z stays full-precision (32-bit) after shift+bias
//    - Saturation to 16-bit only at LUT input
//    - Two-stage activation: LOAD → EXEC (Icarus-compatible)
// =============================================================================
module lstm_cell #(
    parameter INPUT_SIZE  = 2,
    parameter HIDDEN_SIZE = 35
)(
    input  logic clk,
    input  logic rst_n,
    input  logic clear_state,

    input  logic start,
    output logic done,

    output logic [6:0] x_addr,
    input  logic signed [15:0] x_data,

    output logic signed [15:0] h_out [0:HIDDEN_SIZE-1],

    input  logic signed [15:0] w_rom  [0:INPUT_SIZE*4*HIDDEN_SIZE-1],
    input  logic signed [15:0] rw_rom [0:HIDDEN_SIZE*4*HIDDEN_SIZE-1],
    input  logic signed [15:0] b_rom  [0:4*HIDDEN_SIZE-1],

    input  logic signed [15:0] sigmoid_lut  [0:511],
    input  logic signed [15:0] tanh_lut_rom [0:511]
);

    localparam GATES     = 4 * HIDDEN_SIZE;
    localparam FRAC_BITS = 14;

    typedef enum logic [2:0] {
        S_IDLE, S_MAC_W, S_MAC_RW, S_BIAS, S_ACT_LOAD, S_ACT_EXEC, S_DONE
    } state_t;
    state_t state;

    logic [6:0] k_cnt;
    logic [5:0] u_cnt;

    // Accumulators — 48-bit signed for MAC
    logic signed [47:0] acc [0:GATES-1];

    // z values — kept as 32-bit (matches C++ int64_t after >>14 + bias)
    logic signed [31:0] z_val [0:GATES-1];

    // Internal state — 16-bit Q1.14
    logic signed [15:0] c_reg [0:HIDDEN_SIZE-1];
    logic signed [15:0] h_reg [0:HIDDEN_SIZE-1];

    assign x_addr = k_cnt;
    assign done   = (state == S_DONE);

    genvar gi;
    generate
        for (gi = 0; gi < HIDDEN_SIZE; gi++) begin : hc
            assign h_out[gi] = h_reg[gi];
        end
    endgenerate

    // ---- Sat16: saturate any value to signed 16-bit ----
    function automatic logic signed [15:0] sat16(input logic signed [47:0] v);
        if (v > 48'sd32767)        return 16'sd32767;
        else if (v < -48'sd32768)  return -16'sd32768;
        else                        return v[15:0];
    endfunction

    // ---- LUT index: map Q1.14 value to [0,511] ----
    // Matches C++ exactly: idx = shifted * 511 / 262144 = (shifted * 511) >> 18
    function automatic logic [8:0] get_lut_idx(input logic signed [15:0] val);
        reg signed [18:0] sh;
        reg [27:0] prod;  // 18-bit * 9-bit = 27-bit max
        sh = val + 19'sd131072;
        if (sh < 0)            return 9'd0;
        else if (sh > 262143)  return 9'd511;
        else begin
            prod = sh[17:0] * 18'd511;
            return prod[26:18];  // >> 18
        end
    endfunction

    // ---- Registered gate values for activation (avoid Icarus dynamic index) ----
    logic signed [15:0] r_zi, r_zf, r_zg, r_zo, r_cprev;

    // ---- Combinational activation from registered values ----
    logic [8:0] idx_i, idx_f, idx_g, idx_o, idx_c;
    logic signed [15:0] gate_i, gate_f, gate_g, gate_o;
    logic signed [31:0] fc_prod, ig_prod, oh_prod;
    logic signed [15:0] c_new_val, tanh_c, h_new_val;

    assign idx_i = get_lut_idx(r_zi);
    assign idx_f = get_lut_idx(r_zf);
    assign idx_g = get_lut_idx(r_zg);
    assign idx_o = get_lut_idx(r_zo);

    assign gate_i = sigmoid_lut[idx_i];
    assign gate_f = sigmoid_lut[idx_f];
    assign gate_g = tanh_lut_rom[idx_g];
    assign gate_o = sigmoid_lut[idx_o];

    assign fc_prod   = ($signed(gate_f) * $signed(r_cprev)) >>> FRAC_BITS;
    assign ig_prod   = ($signed(gate_i) * $signed(gate_g))  >>> FRAC_BITS;
    assign c_new_val = sat16($signed(fc_prod) + $signed(ig_prod));

    assign idx_c   = get_lut_idx(c_new_val);
    assign tanh_c  = tanh_lut_rom[idx_c];
    assign oh_prod = ($signed(gate_o) * $signed(tanh_c)) >>> FRAC_BITS;
    assign h_new_val = sat16(oh_prod);

    // ---- FSM + Datapath ----
    integer g;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_IDLE;
            k_cnt <= 0; u_cnt <= 0;
            r_zi <= 0; r_zf <= 0; r_zg <= 0; r_zo <= 0; r_cprev <= 0;
            for (g = 0; g < GATES; g++) begin acc[g] <= 0; z_val[g] <= 0; end
            for (g = 0; g < HIDDEN_SIZE; g++) begin c_reg[g] <= 0; h_reg[g] <= 0; end
        end else begin
            if (clear_state) begin
                for (g = 0; g < HIDDEN_SIZE; g++) begin
                    c_reg[g] <= 0; h_reg[g] <= 0;
                end
            end

            case (state)
                S_IDLE: begin
                    if (start) begin
                        state <= S_MAC_W;
                        k_cnt <= 0;
                        for (g = 0; g < GATES; g++) acc[g] <= 0;
                    end
                end

                S_MAC_W: begin
                    for (g = 0; g < GATES; g++)
                        acc[g] <= acc[g] + $signed(x_data) * $signed(w_rom[k_cnt * GATES + g]);
                    if (k_cnt == INPUT_SIZE - 1) begin
                        state <= S_MAC_RW; k_cnt <= 0;
                    end else k_cnt <= k_cnt + 1;
                end

                S_MAC_RW: begin
                    for (g = 0; g < GATES; g++)
                        acc[g] <= acc[g] + $signed(h_reg[k_cnt]) * $signed(rw_rom[k_cnt * GATES + g]);
                    if (k_cnt == HIDDEN_SIZE - 1) begin
                        state <= S_BIAS; k_cnt <= 0;
                    end else k_cnt <= k_cnt + 1;
                end

                // z stays 32-bit (NOT saturated) — matches C++ golden model
                S_BIAS: begin
                    for (g = 0; g < GATES; g++)
                        z_val[g] <= (acc[g] >>> FRAC_BITS) + $signed(b_rom[g]);
                    state <= S_ACT_LOAD;
                    u_cnt <= 0;
                end

                // Register z values for current unit — saturate to 16-bit HERE
                // (matches C++ which clamps to int16 range at LUT input)
                S_ACT_LOAD: begin
                    r_zi    <= sat16(z_val[u_cnt]);
                    r_zf    <= sat16(z_val[HIDDEN_SIZE + u_cnt]);
                    r_zg    <= sat16(z_val[2*HIDDEN_SIZE + u_cnt]);
                    r_zo    <= sat16(z_val[3*HIDDEN_SIZE + u_cnt]);
                    r_cprev <= c_reg[u_cnt];
                    state   <= S_ACT_EXEC;
                end

                S_ACT_EXEC: begin
                    c_reg[u_cnt] <= c_new_val;
                    h_reg[u_cnt] <= h_new_val;

                    if (u_cnt == HIDDEN_SIZE - 1)
                        state <= S_DONE;
                    else begin
                        u_cnt <= u_cnt + 1;
                        state <= S_ACT_LOAD;
                    end
                end

                S_DONE: state <= S_IDLE;
                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
