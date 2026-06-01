`timescale 1ns / 1ps
// =============================================================================
//  BiLSTM + CNN EQUALIZER — TOP MODULE (V2)
//  Fixed in_ready reset logic and parameterized LSTM cell
// =============================================================================
module bilstm_cnn_top (
    input  wire clk,
    input  wire rst_n,
    input  wire valid_in,
    input  wire signed [15:0] in_I, in_Q,
    input  wire seq_start,
    output reg signed [15:0] out_I, out_Q,
    output reg out_valid, seq_done
);
    localparam SEQ_LEN=81; localparam N_H=35;

    reg signed [15:0] L1_W[0:559], L1_RW[0:9799], L1_b[0:279];
    reg signed [15:0] L2_W[0:19599], L2_RW[0:9799], L2_b[0:279];
    reg signed [15:0] L3_W[0:2939], L3_b[0:1];
    reg signed [15:0] sigm_lut[0:511], tanh_lut[0:511];

    initial begin
        $readmemh("hex_files_bilstm/L1_forward_W.hex",  L1_W, 0, 279);
        $readmemh("hex_files_bilstm/L1_backward_W.hex", L1_W, 280, 559);
        $readmemh("hex_files_bilstm/L1_forward_RW.hex", L1_RW, 0, 4899);
        $readmemh("hex_files_bilstm/L1_backward_RW.hex",L1_RW, 4900, 9799);
        $readmemh("hex_files_bilstm/L1_forward_b.hex",  L1_b, 0, 139);
        $readmemh("hex_files_bilstm/L1_backward_b.hex", L1_b, 140, 279);
        $readmemh("hex_files_bilstm/L2_forward_W.hex",  L2_W, 0, 9799);
        $readmemh("hex_files_bilstm/L2_backward_W.hex", L2_W, 9800, 19599);
        $readmemh("hex_files_bilstm/L2_forward_RW.hex", L2_RW, 0, 4899);
        $readmemh("hex_files_bilstm/L2_backward_RW.hex",L2_RW, 4900, 9799);
        $readmemh("hex_files_bilstm/L2_forward_b.hex",  L2_b, 0, 139);
        $readmemh("hex_files_bilstm/L2_backward_b.hex", L2_b, 140, 279);
        $readmemh("hex_files_bilstm/L3_W.hex", L3_W);
        $readmemh("hex_files_bilstm/L3_b.hex", L3_b);
        $readmemh("hex_files_bilstm/sigmoid_lut.hex", sigm_lut);
        $readmemh("hex_files_bilstm/tanh_lut.hex", tanh_lut);
    end

    reg signed [15:0] in_buf[0:161], l1f_h[0:2834], l1b_h[0:2834], bl1_buf[0:5669], l2f_h[0:2834], l2b_h[0:2834], bl2_buf[0:5669];
    
`ifdef SIMULATION
    integer i_sim;
    initial begin
        for (i_sim = 0; i_sim < 162; i_sim=i_sim+1) in_buf[i_sim] = 0;
        for (i_sim = 0; i_sim < 2835; i_sim=i_sim+1) begin
            l1f_h[i_sim] = 0; l1b_h[i_sim] = 0;
            l2f_h[i_sim] = 0; l2b_h[i_sim] = 0;
        end
        for (i_sim = 0; i_sim < 5670; i_sim=i_sim+1) begin
            bl1_buf[i_sim] = 0; bl2_buf[i_sim] = 0;
        end
    end
`endif

    reg [6:0] in_cnt; reg in_ready;
    reg processing;
    
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin 
            in_cnt <= 0; in_ready <= 0; 
        end else if (seq_start) begin 
            in_cnt <= 0; in_ready <= 0; 
        end else if (processing) begin
            in_ready <= 0;
        end else if (valid_in && !in_ready) begin
            in_buf[in_cnt*2+0] <= in_I; in_buf[in_cnt*2+1] <= in_Q;
            if (in_cnt == 80) in_ready <= 1;
            in_cnt <= in_cnt + 1;
        end
    end

    reg [3:0] mst; reg [6:0] t_idx; reg is_bwd;
    wire [14:0] l1_off_w  = is_bwd ? 280 : 0;
    wire [14:0] l1_off_rw = is_bwd ? 4900 : 0;
    wire [14:0] l1_off_b  = is_bwd ? 140 : 0;
    wire [14:0] l2_off_w  = is_bwd ? 9800 : 0;
    wire [14:0] l2_off_rw = is_bwd ? 4900 : 0;
    wire [14:0] l2_off_b  = is_bwd ? 140 : 0;

    wire l1_start, l1_done, l1_clear, l2_start, l2_done, l2_clear;
    wire [6:0] l1_xa, l2_xa; reg signed [15:0] l1_xd, l2_xd;
    wire [35*16-1:0] l1_h_flat, l2_h_flat;

    wire [560*16-1:0] L1_W_f; wire [9800*16-1:0] L1_RW_f; wire [280*16-1:0] L1_b_f;
    wire [19600*16-1:0] L2_W_f; wire [9800*16-1:0] L2_RW_f; wire [280*16-1:0] L2_b_f;
    wire [512*16-1:0] sig_f, tnh_f;
    genvar g; generate
        for (g=0; g<560; g=g+1) assign L1_W_f[g*16+:16] = L1_W[g];
        for (g=0; g<9800; g=g+1) assign L1_RW_f[g*16+:16] = L1_RW[g];
        for (g=0; g<280; g=g+1) assign L1_b_f[g*16+:16] = L1_b[g];
        for (g=0; g<19600; g=g+1) assign L2_W_f[g*16+:16] = L2_W[g];
        for (g=0; g<9800; g=g+1) assign L2_RW_f[g*16+:16] = L2_RW[g];
        for (g=0; g<280; g=g+1) assign L2_b_f[g*16+:16] = L2_b[g];
        for (g=0; g<512; g=g+1) begin assign sig_f[g*16+:16] = sigm_lut[g]; assign tnh_f[g*16+:16] = tanh_lut[g]; end
    endgenerate

    lstm_cell_flat #(.INPUT_SIZE(2), .HIDDEN_SIZE(35), .W_SIZE(560), .RW_SIZE(9800), .B_SIZE(280)) u_l1 (
        .clk(clk), .rst_n(rst_n), .clear_state(l1_clear), .start(l1_start), .done(l1_done),
        .x_addr(l1_xa), .x_data(l1_xd), .h_out_flat(l1_h_flat), .w_rom_flat(L1_W_f), .rw_rom_flat(L1_RW_f), .b_rom_flat(L1_b_f),
        .off_w(l1_off_w), .off_rw(l1_off_rw), .off_b(l1_off_b), .sigm_lut_flat(sig_f), .tanh_lut_flat(tnh_f)
    );

    lstm_cell_flat #(.INPUT_SIZE(70), .HIDDEN_SIZE(35), .W_SIZE(19600), .RW_SIZE(9800), .B_SIZE(280)) u_l2 (
        .clk(clk), .rst_n(rst_n), .clear_state(l2_clear), .start(l2_start), .done(l2_done),
        .x_addr(l2_xa), .x_data(l2_xd), .h_out_flat(l2_h_flat), .w_rom_flat(L2_W_f), .rw_rom_flat(L2_RW_f), .b_rom_flat(L2_b_f),
        .off_w(l2_off_w), .off_rw(l2_off_rw), .off_b(l2_off_b), .sigm_lut_flat(sig_f), .tanh_lut_flat(tnh_f)
    );

    wire conv_v, conv_d; wire signed [15:0] conv_o[0:1];
    conv1d_layer #(.SEQ_IN(81), .IN_CH(70), .KERNEL(21), .OUT_F(2)) u_conv (
        .clk(clk), .rst_n(rst_n), .start(mst==10 && t_idx==80), .done(conv_d), .seq_in(bl2_buf),
        .out_data(conv_o), .out_valid(conv_v), .w_rom(L3_W), .b_rom(L3_b), .out_pos()
    );

    always @(*) l1_xd = in_buf[t_idx * 2 + l1_xa];
    always @(*) l2_xd = bl1_buf[t_idx * 70 + l2_xa];

    integer k;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin mst <= 0; t_idx <= 0; is_bwd <= 0; out_valid <= 0; seq_done <= 0; processing <= 0; end
        else begin
            out_valid <= 0; seq_done <= 0;
            case (mst)
                0: if (in_ready) begin mst <= 1; t_idx <= 0; is_bwd <= 0; processing <= 1; end
                1: mst <= 2;
                2: if (l1_done) begin
                    for (k=0; k<35; k=k+1) l1f_h[t_idx*35+k] <= l1_h_flat[k*16+:16];
                    if (t_idx == 80) begin mst <= 3; t_idx <= 80; is_bwd <= 1; end else begin t_idx <= t_idx + 1; mst <= 1; end
                end
                3: mst <= 4;
                4: if (l1_done) begin
                    for (k=0; k<35; k=k+1) l1b_h[t_idx*35+k] <= l1_h_flat[k*16+:16];
                    if (t_idx == 0) begin mst <= 5; t_idx <= 0; end else begin t_idx <= t_idx - 1; mst <= 3; end
                end
                5: begin
                    for (k=0; k<35; k=k+1) begin bl1_buf[t_idx*70+k] <= l1f_h[t_idx*35+k]; bl1_buf[t_idx*70+35+k] <= l1b_h[t_idx*35+k]; end
                    if (t_idx == 80) begin mst <= 6; t_idx <= 0; is_bwd <= 0; end else t_idx <= t_idx + 1;
                end
                6: mst <= 7;
                7: if (l2_done) begin
                    for (k=0; k<35; k=k+1) l2f_h[t_idx*35+k] <= l2_h_flat[k*16+:16];
                    if (t_idx == 80) begin mst <= 8; t_idx <= 80; is_bwd <= 1; end else begin t_idx <= t_idx + 1; mst <= 6; end
                end
                8: mst <= 9;
                9: if (l2_done) begin
                    for (k=0; k<35; k=k+1) l2b_h[t_idx*35+k] <= l2_h_flat[k*16+:16];
                    if (t_idx == 0) begin mst <= 10; t_idx <= 0; end else begin t_idx <= t_idx - 1; mst <= 8; end
                end
                10: begin
                    for (k=0; k<35; k=k+1) begin bl2_buf[t_idx*70+k] <= l2f_h[t_idx*35+k]; bl2_buf[t_idx*70+35+k] <= l2b_h[t_idx*35+k]; end
                    if (t_idx == 80) mst <= 11; else t_idx <= t_idx + 1;
                end
                11: begin
                    if (conv_v) begin out_I <= conv_o[0]; out_Q <= conv_o[1]; out_valid <= 1; end
                    if (conv_d) begin seq_done <= 1; mst <= 12; processing <= 0; end
                end
                12: mst <= 0;
            endcase
        end
    end
    assign l1_start = (mst==1 || mst==3); assign l1_clear = (mst==1 && t_idx==0) || (mst==3 && t_idx==80);
    assign l2_start = (mst==6 || mst==8); assign l2_clear = (mst==6 && t_idx==0) || (mst==8 && t_idx==80);

`ifdef SIMULATION
    reg [6:0] out_cnt_dbg;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n || mst == 0)
            out_cnt_dbg <= 0;
        else if (out_valid)
            out_cnt_dbg <= out_cnt_dbg + 1;
    end
    always @(posedge clk) begin
        if (seq_done) begin
            if (out_cnt_dbg != 61) $display("ERROR: Expected 61 outputs, got %0d", out_cnt_dbg);
        end
    end
`endif

endmodule

module lstm_cell_flat #(parameter INPUT_SIZE=2, HIDDEN_SIZE=35, W_SIZE=280, RW_SIZE=4900, B_SIZE=140)(
    input wire clk, rst_n, clear_state, start, output reg done,
    output wire [6:0] x_addr, input wire signed [15:0] x_data,
    output wire [HIDDEN_SIZE*16-1:0] h_out_flat,
    input wire [W_SIZE*16-1:0] w_rom_flat, input wire [RW_SIZE*16-1:0] rw_rom_flat, input wire [B_SIZE*16-1:0] b_rom_flat,
    input wire [14:0] off_w, off_rw, off_b,
    input wire [512*16-1:0] sigm_lut_flat, input wire [512*16-1:0] tanh_lut_flat
);
    localparam GATES = 4 * HIDDEN_SIZE;
    reg [2:0] state; reg [6:0] k_cnt; reg [5:0] u_cnt;
    reg signed [63:0] acc[0:GATES-1]; reg signed [31:0] z_val[0:GATES-1];
    reg signed [15:0] c_reg[0:HIDDEN_SIZE-1], h_reg[0:HIDDEN_SIZE-1];
    assign x_addr = k_cnt;
    genvar gi; generate for (gi=0; gi<HIDDEN_SIZE; gi=gi+1) assign h_out_flat[gi*16+:16] = h_reg[gi]; endgenerate
    
    function signed [15:0] sat16(input signed [63:0] v);
        begin if (v > 32767) sat16 = 32767; else if (v < -32768) sat16 = -32768; else sat16 = v[15:0]; end
    endfunction
    function [8:0] get_idx(input signed [15:0] v);
        reg signed [18:0] sh; reg [27:0] p;
        begin sh = v + 131072; if (sh<0) get_idx=0; else if (sh>262143) get_idx=511; else begin p=sh[17:0]*511; get_idx=p[26:18]; end end
    endfunction

    reg signed [15:0] r_zi, r_zf, r_zg, r_zo, r_cp;
    wire [8:0] i_i = get_idx(r_zi), i_f = get_idx(r_zf), i_g = get_idx(r_zg), i_o = get_idx(r_zo);
    wire signed [15:0] g_i = sigm_lut_flat[i_i*16+:16], g_f = sigm_lut_flat[i_f*16+:16], g_g = tanh_lut_flat[i_g*16+:16], g_o = sigm_lut_flat[i_o*16+:16];
    wire signed [31:0] fc = ($signed(g_f)*$signed(r_cp))>>>14, ig = ($signed(g_i)*$signed(g_g))>>>14;
    wire signed [15:0] c_n = sat16(fc+ig), t_c = tanh_lut_flat[get_idx(c_n)*16+:16];
    wire signed [15:0] h_n = sat16(($signed(g_o)*$signed(t_c))>>>14);

    integer gl;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin state <= 0; k_cnt <= 0; u_cnt <= 0; done <= 0; end
        else begin
            if (clear_state) for (gl=0; gl<HIDDEN_SIZE; gl=gl+1) begin c_reg[gl]<=0; h_reg[gl]<=0; end
            case (state)
                0: begin done <= 0; if (start) begin state <= 1; k_cnt <= 0; for (gl=0; gl<GATES; gl=gl+1) acc[gl] <= 0; end end
                1: begin for (gl=0; gl<GATES; gl=gl+1) acc[gl] <= acc[gl] + $signed(x_data)*$signed(w_rom_flat[(off_w + k_cnt*GATES + gl)*16+:16]);
                    if (k_cnt == INPUT_SIZE-1) begin state <= 2; k_cnt <= 0; end else k_cnt <= k_cnt + 1; end
                2: begin for (gl=0; gl<GATES; gl=gl+1) acc[gl] <= acc[gl] + $signed(h_reg[k_cnt])*$signed(rw_rom_flat[(off_rw + k_cnt*GATES + gl)*16+:16]);
                    if (k_cnt == HIDDEN_SIZE-1) begin state <= 3; k_cnt <= 0; end else k_cnt <= k_cnt + 1; end
                3: begin for (gl=0; gl<GATES; gl=gl+1) z_val[gl] <= (acc[gl]>>>14) + $signed(b_rom_flat[(off_b + gl)*16+:16]); state <= 4; u_cnt <= 0; end
                4: begin r_zi <= sat16(z_val[u_cnt]); r_zf <= sat16(z_val[HIDDEN_SIZE+u_cnt]); r_zg <= sat16(z_val[2*HIDDEN_SIZE+u_cnt]); r_zo <= sat16(z_val[3*HIDDEN_SIZE+u_cnt]); r_cp <= c_reg[u_cnt]; state <= 5; end
                5: begin c_reg[u_cnt] <= c_n; h_reg[u_cnt] <= h_n; if (u_cnt == HIDDEN_SIZE-1) state <= 6; else begin u_cnt <= u_cnt + 1; state <= 4; end end
                6: begin done <= 1; state <= 0; end
            endcase
        end
    end
endmodule
