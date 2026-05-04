`timescale 1ns / 1ps
// =============================================================================
//  CONV1D LAYER — Valid padding, Q1.14 fixed-point
//
//  Input : [SEQ_IN][IN_CH]  stored in input buffer
//  Output: [SEQ_OUT][OUT_F] where SEQ_OUT = SEQ_IN - KERNEL + 1
//
//  Serial MAC: iterates over kernel positions and input channels.
//  Processes one output position at a time, both filters in parallel.
// =============================================================================
module conv1d_layer #(
    parameter SEQ_IN   = 81,
    parameter IN_CH    = 70,
    parameter KERNEL   = 21,
    parameter OUT_F    = 2
)(
    input  logic clk,
    input  logic rst_n,

    input  logic start,
    output logic done,

    // Input data — full sequence buffer
    input  logic signed [15:0] seq_in [0:SEQ_IN-1][0:IN_CH-1],

    // Output data — one position at a time
    output logic signed [15:0] out_data [0:OUT_F-1],
    output logic out_valid,                 // pulses for each output position
    output logic [$clog2(SEQ_IN):0] out_pos, // current output position index

    // Weight ROM
    input  logic signed [15:0] w_rom [0:KERNEL*IN_CH*OUT_F-1],
    input  logic signed [15:0] b_rom [0:OUT_F-1]
);

    localparam SEQ_OUT  = SEQ_IN - KERNEL + 1;  // 61
    localparam FRAC_BITS = 14;

    typedef enum logic [2:0] {
        S_IDLE,
        S_MAC,       // accumulate over kernel*in_ch
        S_BIAS,      // shift + add bias
        S_OUTPUT,    // latch output
        S_NEXT,      // advance to next position
        S_DONE
    } state_t;

    state_t state;

    // Position counter (0..SEQ_OUT-1)
    logic [$clog2(SEQ_OUT):0] pos;

    // MAC counters
    logic [$clog2(KERNEL):0]  k_cnt;
    logic [$clog2(IN_CH):0]   c_cnt;

    // Accumulators — one per output filter
    logic signed [47:0] acc [0:OUT_F-1];

    // Saturation
    function automatic logic signed [15:0] sat16(input logic signed [47:0] val);
        if (val > 48'sd32767)        return 16'sd32767;
        else if (val < -48'sd32768)  return -16'sd32768;
        else                          return val[15:0];
    endfunction

    assign out_pos = pos;

    integer f;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            pos       <= 0;
            k_cnt     <= 0;
            c_cnt     <= 0;
            out_valid <= 0;
            done      <= 0;
            for (f = 0; f < OUT_F; f++) begin
                acc[f]      <= 0;
                out_data[f] <= 0;
            end
        end else begin
            out_valid <= 0;
            done      <= 0;

            case (state)
                S_IDLE: begin
                    if (start) begin
                        state <= S_MAC;
                        pos   <= 0;
                        k_cnt <= 0;
                        c_cnt <= 0;
                        for (f = 0; f < OUT_F; f++)
                            acc[f] <= 0;
                    end
                end

                S_MAC: begin
                    // acc[f] += seq_in[pos+k_cnt][c_cnt] * w_rom[k_cnt*IN_CH*OUT_F + c_cnt*OUT_F + f]
                    for (f = 0; f < OUT_F; f++) begin
                        acc[f] <= acc[f] +
                            ($signed({{32{seq_in[pos + k_cnt][c_cnt][15]}}, seq_in[pos + k_cnt][c_cnt]}) *
                             $signed({{32{w_rom[k_cnt*IN_CH*OUT_F + c_cnt*OUT_F + f][15]}}, w_rom[k_cnt*IN_CH*OUT_F + c_cnt*OUT_F + f]}));
                    end

                    // Advance counters
                    if (c_cnt == IN_CH - 1) begin
                        c_cnt <= 0;
                        if (k_cnt == KERNEL - 1) begin
                            k_cnt <= 0;
                            state <= S_BIAS;
                        end else begin
                            k_cnt <= k_cnt + 1;
                        end
                    end else begin
                        c_cnt <= c_cnt + 1;
                    end
                end

                S_BIAS: begin
                    // out = (acc >> FRAC_BITS) + bias
                    for (f = 0; f < OUT_F; f++) begin
                        out_data[f] <= sat16((acc[f] >>> FRAC_BITS) + 
                            $signed({{32{b_rom[f][15]}}, b_rom[f]}));
                    end
                    state <= S_OUTPUT;
                end

                S_OUTPUT: begin
                    out_valid <= 1;
                    state     <= S_NEXT;
                end

                S_NEXT: begin
                    if (pos == SEQ_OUT - 1) begin
                        state <= S_DONE;
                    end else begin
                        pos   <= pos + 1;
                        k_cnt <= 0;
                        c_cnt <= 0;
                        for (f = 0; f < OUT_F; f++)
                            acc[f] <= 0;
                        state <= S_MAC;
                    end
                end

                S_DONE: begin
                    done  <= 1;
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
