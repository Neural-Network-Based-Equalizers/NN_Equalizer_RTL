`timescale 1ns / 1ps
// =============================================================================
//  CONV1D LAYER — Valid padding, Q1.14 fixed-point
//  Icarus-compatible version using 1D array ports.
// =============================================================================
module conv1d_layer #(
    parameter SEQ_IN   = 81,
    parameter IN_CH    = 70,
    parameter KERNEL   = 21,
    parameter OUT_F    = 2
)(
    input  wire clk,
    input  wire rst_n,

    input  wire start,
    output reg  done,

    // Input data — 1D array of sequence buffer
    input  wire signed [15:0] seq_in [0:SEQ_IN*IN_CH-1],

    // Output data — one position at a time
    output reg signed [15:0] out_data [0:OUT_F-1],
    output reg out_valid,
    output wire [$clog2(SEQ_IN):0] out_pos,

    // Weight ROM — 1D arrays
    input  wire signed [15:0] w_rom [0:KERNEL*IN_CH*OUT_F-1],
    input  wire signed [15:0] b_rom [0:OUT_F-1]
);

    localparam SEQ_OUT   = SEQ_IN - KERNEL + 1; // 61
    localparam FRAC_BITS = 14;

    localparam S_IDLE   = 3'd0;
    localparam S_MAC    = 3'd1;
    localparam S_BIAS   = 3'd2;
    localparam S_OUTPUT = 3'd3;
    localparam S_NEXT   = 3'd4;
    localparam S_DONE   = 3'd5;

    reg [2:0] state;
    reg [$clog2(SEQ_OUT):0] pos;
    reg [$clog2(KERNEL):0]  k_cnt;
    reg [$clog2(IN_CH):0]   c_cnt;

    reg signed [47:0] acc [0:OUT_F-1];

    assign out_pos = pos;

    function signed [15:0] sat16(input signed [47:0] val);
        begin
            if (val > 48'sd32767)        sat16 = 16'sd32767;
            else if (val < -48'sd32768)  sat16 = -16'sd32768;
            else                          sat16 = val[15:0];
        end
    endfunction

    integer f;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_IDLE; pos <= 0; k_cnt <= 0; c_cnt <= 0;
            out_valid <= 0; done <= 0;
            for (f = 0; f < OUT_F; f = f + 1) begin acc[f] <= 0; out_data[f] <= 0; end
        end else begin
            out_valid <= 0; done <= 0;

            case (state)
                S_IDLE: begin
                    if (start) begin
                        state <= S_MAC; pos <= 0; k_cnt <= 0; c_cnt <= 0;
                        for (f = 0; f < OUT_F; f = f + 1) acc[f] <= 0;
                    end
                end

                S_MAC: begin
                    for (f = 0; f < OUT_F; f = f + 1) begin
                        acc[f] <= acc[f] + 
                            $signed(seq_in[(pos + k_cnt)*IN_CH + c_cnt]) *
                            $signed(w_rom[k_cnt*IN_CH*OUT_F + c_cnt*OUT_F + f]);
                    end

                    if (c_cnt == IN_CH - 1) begin
                        c_cnt <= 0;
                        if (k_cnt == KERNEL - 1) begin k_cnt <= 0; state <= S_BIAS; end
                        else k_cnt <= k_cnt + 1;
                    end else begin
                        c_cnt <= c_cnt + 1;
                    end
                end

                S_BIAS: begin
                    for (f = 0; f < OUT_F; f = f + 1) begin
                        out_data[f] <= sat16((acc[f] >>> FRAC_BITS) + $signed(b_rom[f]));
                    end
                    state <= S_OUTPUT;
                end

                S_OUTPUT: begin out_valid <= 1; state <= S_NEXT; end

                S_NEXT: begin
                    $display("[%0t] conv1d: S_NEXT reached, pos=%0d", $time, pos);
                    if (pos == SEQ_OUT - 1) state <= S_DONE;
                    else begin
                        pos <= pos + 1; k_cnt <= 0; c_cnt <= 0;
                        for (f = 0; f < OUT_F; f = f + 1) acc[f] <= 0;
                        state <= S_MAC;
                    end
                end

                S_DONE: begin done <= 1; state <= S_IDLE; end
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
