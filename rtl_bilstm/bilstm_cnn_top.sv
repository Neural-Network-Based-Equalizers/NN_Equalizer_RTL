`timescale 1ns / 1ps
// =============================================================================
//  BiLSTM + CNN EQUALIZER — TOP MODULE
//
//  Architecture (paper):
//    Input  : [81, 2]  →  BiLSTM1 [81,70]  →  BiLSTM2 [81,70]  →  Conv1D [61,2]
//
//  Processing: fully sequential (area-optimised, one LSTM cell reused per layer)
//    Phase 1: Buffer 81 input symbols
//    Phase 2: BiLSTM1 forward  (81 time steps, input_size=2)
//    Phase 3: BiLSTM1 backward (81 time steps, input_size=2)
//    Phase 4: Concatenate forward+backward → bilstm1_out[81][70]
//    Phase 5: BiLSTM2 forward  (81 time steps, input_size=70)
//    Phase 6: BiLSTM2 backward (81 time steps, input_size=70)
//    Phase 7: Concatenate → bilstm2_out[81][70]
//    Phase 8: Conv1D → 61 output pairs
// =============================================================================
module bilstm_cnn_top (
    input  logic clk,
    input  logic rst_n,

    // Input: feed 81 symbols sequentially (I,Q) with valid_in
    input  logic valid_in,
    input  logic signed [15:0] in_I,
    input  logic signed [15:0] in_Q,
    input  logic seq_start,

    // Output: 61 symbols, pulsed on out_valid
    output logic signed [15:0] out_I,
    output logic signed [15:0] out_Q,
    output logic out_valid,
    output logic seq_done
);

    // ---- Parameters ----
    localparam SEQ_LEN    = 81;
    localparam OUT_LEN    = 61;
    localparam N_FEAT     = 2;
    localparam N_H        = 35;
    localparam N_CONCAT   = 70;
    localparam KERNEL     = 21;
    localparam N_FILT     = 2;

    // ---- Weight ROMs ----
    logic signed [15:0] L1F_W  [0:N_FEAT*4*N_H-1];
    logic signed [15:0] L1F_RW [0:N_H*4*N_H-1];
    logic signed [15:0] L1F_b  [0:4*N_H-1];
    logic signed [15:0] L1B_W  [0:N_FEAT*4*N_H-1];
    logic signed [15:0] L1B_RW [0:N_H*4*N_H-1];
    logic signed [15:0] L1B_b  [0:4*N_H-1];

    logic signed [15:0] L2F_W  [0:N_CONCAT*4*N_H-1];
    logic signed [15:0] L2F_RW [0:N_H*4*N_H-1];
    logic signed [15:0] L2F_b  [0:4*N_H-1];
    logic signed [15:0] L2B_W  [0:N_CONCAT*4*N_H-1];
    logic signed [15:0] L2B_RW [0:N_H*4*N_H-1];
    logic signed [15:0] L2B_b  [0:4*N_H-1];

    logic signed [15:0] L3_W [0:KERNEL*N_CONCAT*N_FILT-1];
    logic signed [15:0] L3_b [0:N_FILT-1];

    logic signed [15:0] sigmoid_lut [0:511];
    logic signed [15:0] tanh_lut    [0:511];

    initial begin
        $readmemh("hex_files_bilstm/L1_forward_W.hex",   L1F_W);
        $readmemh("hex_files_bilstm/L1_forward_RW.hex",  L1F_RW);
        $readmemh("hex_files_bilstm/L1_forward_b.hex",   L1F_b);
        $readmemh("hex_files_bilstm/L1_backward_W.hex",  L1B_W);
        $readmemh("hex_files_bilstm/L1_backward_RW.hex", L1B_RW);
        $readmemh("hex_files_bilstm/L1_backward_b.hex",  L1B_b);
        $readmemh("hex_files_bilstm/L2_forward_W.hex",   L2F_W);
        $readmemh("hex_files_bilstm/L2_forward_RW.hex",  L2F_RW);
        $readmemh("hex_files_bilstm/L2_forward_b.hex",   L2F_b);
        $readmemh("hex_files_bilstm/L2_backward_W.hex",  L2B_W);
        $readmemh("hex_files_bilstm/L2_backward_RW.hex", L2B_RW);
        $readmemh("hex_files_bilstm/L2_backward_b.hex",  L2B_b);
        $readmemh("hex_files_bilstm/L3_W.hex",           L3_W);
        $readmemh("hex_files_bilstm/L3_b.hex",           L3_b);
        $readmemh("hex_files_bilstm/sigmoid_lut.hex",    sigmoid_lut);
        $readmemh("hex_files_bilstm/tanh_lut.hex",       tanh_lut);
    end

    // ---- Input buffer [81][2] ----
    logic signed [15:0] in_buf [0:SEQ_LEN-1][0:N_FEAT-1];
    logic [6:0] in_cnt;
    logic in_ready;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            in_cnt   <= 0;
            in_ready <= 0;
        end else if (seq_start) begin
            in_cnt   <= 0;
            in_ready <= 0;
        end else if (valid_in && !in_ready) begin
            in_buf[in_cnt][0] <= in_I;
            in_buf[in_cnt][1] <= in_Q;
            if (in_cnt == SEQ_LEN - 1)
                in_ready <= 1;
            in_cnt <= in_cnt + 1;
        end
    end

    // ---- Intermediate buffers ----
    logic signed [15:0] l1_fwd_h  [0:SEQ_LEN-1][0:N_H-1];
    logic signed [15:0] l1_bwd_h  [0:SEQ_LEN-1][0:N_H-1];
    logic signed [15:0] bl1_buf   [0:SEQ_LEN-1][0:N_CONCAT-1]; // bilstm1 concat
    logic signed [15:0] l2_fwd_h  [0:SEQ_LEN-1][0:N_H-1];
    logic signed [15:0] l2_bwd_h  [0:SEQ_LEN-1][0:N_H-1];
    logic signed [15:0] bl2_buf   [0:SEQ_LEN-1][0:N_CONCAT-1]; // bilstm2 concat

    // ---- LSTM Cell instances ----
    // L1 cell (input_size = 2)
    logic l1_start, l1_done, l1_clear;
    logic [6:0] l1_xaddr;
    logic signed [15:0] l1_xdata;
    logic signed [15:0] l1_h [0:N_H-1];
    logic signed [15:0] l1_w  [0:N_FEAT*4*N_H-1];
    logic signed [15:0] l1_rw [0:N_H*4*N_H-1];
    logic signed [15:0] l1_b  [0:4*N_H-1];

    lstm_cell #(.INPUT_SIZE(N_FEAT), .HIDDEN_SIZE(N_H)) u_l1 (
        .clk(clk), .rst_n(rst_n), .clear_state(l1_clear),
        .start(l1_start), .done(l1_done),
        .x_addr(l1_xaddr), .x_data(l1_xdata),
        .h_out(l1_h),
        .w_rom(l1_w), .rw_rom(l1_rw), .b_rom(l1_b),
        .sigmoid_lut(sigmoid_lut), .tanh_lut_rom(tanh_lut)
    );

    // L2 cell (input_size = 70)
    logic l2_start, l2_done, l2_clear;
    logic [6:0] l2_xaddr;
    logic signed [15:0] l2_xdata;
    logic signed [15:0] l2_h [0:N_H-1];
    logic signed [15:0] l2_w  [0:N_CONCAT*4*N_H-1];
    logic signed [15:0] l2_rw [0:N_H*4*N_H-1];
    logic signed [15:0] l2_b  [0:4*N_H-1];

    lstm_cell #(.INPUT_SIZE(N_CONCAT), .HIDDEN_SIZE(N_H)) u_l2 (
        .clk(clk), .rst_n(rst_n), .clear_state(l2_clear),
        .start(l2_start), .done(l2_done),
        .x_addr(l2_xaddr), .x_data(l2_xdata),
        .h_out(l2_h),
        .w_rom(l2_w), .rw_rom(l2_rw), .b_rom(l2_b),
        .sigmoid_lut(sigmoid_lut), .tanh_lut_rom(tanh_lut)
    );

    // ---- Conv1D instance ----
    logic conv_start, conv_done, conv_valid;
    logic signed [15:0] conv_out [0:N_FILT-1];
    logic [$clog2(SEQ_LEN):0] conv_pos;

    conv1d_layer #(.SEQ_IN(SEQ_LEN), .IN_CH(N_CONCAT), .KERNEL(KERNEL), .OUT_F(N_FILT))
    u_conv (
        .clk(clk), .rst_n(rst_n),
        .start(conv_start), .done(conv_done),
        .seq_in(bl2_buf),
        .out_data(conv_out), .out_valid(conv_valid), .out_pos(conv_pos),
        .w_rom(L3_W), .b_rom(L3_b)
    );

    // ---- Master FSM ----
    typedef enum logic [3:0] {
        M_IDLE,
        M_L1_FWD_START,
        M_L1_FWD_WAIT,
        M_L1_BWD_START,
        M_L1_BWD_WAIT,
        M_L1_CONCAT,
        M_L2_FWD_START,
        M_L2_FWD_WAIT,
        M_L2_BWD_START,
        M_L2_BWD_WAIT,
        M_CONV,
        M_DONE
    } mfsm_t;
    mfsm_t mst;

    logic [6:0] t_idx;      // current time step index
    logic       is_fwd;     // 1=forward, 0=backward
    logic       conv_started; // prevents repeated conv_start pulses

    // ---- Weight mux ----
    always_comb begin
        for (int i = 0; i < N_FEAT*4*N_H; i++)
            l1_w[i] = is_fwd ? L1F_W[i] : L1B_W[i];
        for (int i = 0; i < N_H*4*N_H; i++)
            l1_rw[i] = is_fwd ? L1F_RW[i] : L1B_RW[i];
        for (int i = 0; i < 4*N_H; i++)
            l1_b[i] = is_fwd ? L1F_b[i] : L1B_b[i];

        for (int i = 0; i < N_CONCAT*4*N_H; i++)
            l2_w[i] = is_fwd ? L2F_W[i] : L2B_W[i];
        for (int i = 0; i < N_H*4*N_H; i++)
            l2_rw[i] = is_fwd ? L2F_RW[i] : L2B_RW[i];
        for (int i = 0; i < 4*N_H; i++)
            l2_b[i] = is_fwd ? L2F_b[i] : L2B_b[i];
    end

    // ---- Input data mux ----
    // L1: reads from in_buf[t_idx][l1_xaddr]
    always_comb begin
        l1_xdata = in_buf[t_idx][l1_xaddr];
    end

    // L2: reads from bl1_buf[t_idx][l2_xaddr]
    always_comb begin
        l2_xdata = bl1_buf[t_idx][l2_xaddr];
    end

    // ---- Master FSM ----
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mst          <= M_IDLE;
            t_idx        <= 0;
            is_fwd       <= 1;
            l1_start     <= 0;
            l1_clear     <= 0;
            l2_start     <= 0;
            l2_clear     <= 0;
            conv_start   <= 0;
            conv_started <= 0;
            out_valid    <= 0;
            seq_done     <= 0;
            out_I        <= 0;
            out_Q        <= 0;
        end else begin
            l1_start   <= 0;
            l2_start   <= 0;
            l1_clear   <= 0;
            l2_clear   <= 0;
            conv_start <= 0;
            out_valid  <= 0;
            seq_done   <= 0;

            case (mst)
                M_IDLE: begin
                    if (in_ready) begin
                        mst      <= M_L1_FWD_START;
                        t_idx    <= 0;
                        is_fwd   <= 1;
                        l1_clear <= 1; // clear h,c for new sequence
                    end
                end

                // ---- BiLSTM1 Forward ----
                M_L1_FWD_START: begin
                    l1_start <= 1;
                    mst      <= M_L1_FWD_WAIT;
                end

                M_L1_FWD_WAIT: begin
                    if (l1_done) begin
                        // Store forward h
                        for (int u = 0; u < N_H; u++)
                            l1_fwd_h[t_idx][u] <= l1_h[u];

                        if (t_idx == SEQ_LEN - 1) begin
                            // Switch to backward
                            mst      <= M_L1_BWD_START;
                            t_idx    <= SEQ_LEN - 1;
                            is_fwd   <= 0;
                            l1_clear <= 1;
                        end else begin
                            t_idx <= t_idx + 1;
                            mst   <= M_L1_FWD_START;
                        end
                    end
                end

                // ---- BiLSTM1 Backward ----
                M_L1_BWD_START: begin
                    l1_start <= 1;
                    mst      <= M_L1_BWD_WAIT;
                end

                M_L1_BWD_WAIT: begin
                    if (l1_done) begin
                        // Store backward h
                        for (int u = 0; u < N_H; u++)
                            l1_bwd_h[t_idx][u] <= l1_h[u];

                        if (t_idx == 0) begin
                            mst <= M_L1_CONCAT;
                        end else begin
                            t_idx <= t_idx - 1;
                            mst   <= M_L1_BWD_START;
                        end
                    end
                end

                // ---- Concatenate BiLSTM1 output ----
                M_L1_CONCAT: begin
                    for (int t = 0; t < SEQ_LEN; t++) begin
                        for (int u = 0; u < N_H; u++) begin
                            bl1_buf[t][u]     <= l1_fwd_h[t][u];
                            bl1_buf[t][N_H+u] <= l1_bwd_h[t][u];
                        end
                    end
                    mst      <= M_L2_FWD_START;
                    t_idx    <= 0;
                    is_fwd   <= 1;
                    l2_clear <= 1;
                end

                // ---- BiLSTM2 Forward ----
                M_L2_FWD_START: begin
                    l2_start <= 1;
                    mst      <= M_L2_FWD_WAIT;
                end

                M_L2_FWD_WAIT: begin
                    if (l2_done) begin
                        for (int u = 0; u < N_H; u++)
                            l2_fwd_h[t_idx][u] <= l2_h[u];

                        if (t_idx == SEQ_LEN - 1) begin
                            mst      <= M_L2_BWD_START;
                            t_idx    <= SEQ_LEN - 1;
                            is_fwd   <= 0;
                            l2_clear <= 1;
                        end else begin
                            t_idx <= t_idx + 1;
                            mst   <= M_L2_FWD_START;
                        end
                    end
                end

                // ---- BiLSTM2 Backward ----
                M_L2_BWD_START: begin
                    l2_start <= 1;
                    mst      <= M_L2_BWD_WAIT;
                end

                M_L2_BWD_WAIT: begin
                    if (l2_done) begin
                        for (int u = 0; u < N_H; u++)
                            l2_bwd_h[t_idx][u] <= l2_h[u];

                        // Concatenate directly
                        for (int u = 0; u < N_H; u++) begin
                            bl2_buf[t_idx][u]     <= l2_fwd_h[t_idx][u];
                            bl2_buf[t_idx][N_H+u] <= l2_h[u];
                        end

                        if (t_idx == 0) begin
                            mst <= M_CONV;
                        end else begin
                            t_idx <= t_idx - 1;
                            mst   <= M_L2_BWD_START;
                        end
                    end
                end

                // ---- Conv1D ----
                M_CONV: begin
                    if (!conv_started) begin
                        conv_start  <= 1;
                        conv_started <= 1;
                    end

                    if (conv_valid) begin
                        out_I     <= conv_out[0];
                        out_Q     <= conv_out[1];
                        out_valid <= 1;
                    end

                    if (conv_done) begin
                        mst          <= M_DONE;
                        conv_started <= 0;
                    end
                end

                M_DONE: begin
                    seq_done <= 1;
                    mst      <= M_IDLE;
                end

                default: mst <= M_IDLE;
            endcase
        end
    end

endmodule
