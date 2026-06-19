// =============================================================================
// Module      : layer1_compute
// Project     : Neural Network Equalizer — ASIC PnR Hardened
// Author      : Hazem Yasser Mahmoud Mohamed
// Description : Layer 1 compute block. 32-neuron ReLU MAC layer.
//               All weight and bias memories are accessed through black-box
//               ROM macro instances (defined in rom_macros.sv). No internal
//               $readmemh or simulation-only arrays exist in this file —
//               the module is 100% synthesisable.
//
//               Synchronous 1-cycle read latency:
//                 tick=1 : addr presented to ROM macro
//                 tick=2 : dout valid, accumulation begins
//                 tick=5 : final accumulate + ReLU + output register + fire
// =============================================================================
`timescale 1ns / 1ps

module layer1_compute (
    input  logic clk, rst_n,
    input  logic valid_in,
    input  logic signed [15:0] win_I [0:4],
    input  logic signed [15:0] win_Q [0:4],
    output logic signed [15:0] l1_out [0:31],
    output logic valid_out
);
    
    logic signed [15:0] l1_latched_I [0:4];
    logic signed [15:0] l1_latched_Q [0:4];
    logic [2:0] l1_tick;
    logic l1_busy;

    // =========================================================================
    // FSM: tick=1 (ROM fetch) -> tick=2..5 (accumulate) -> fire on tick=5
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            l1_tick <= 0; l1_busy <= 0; valid_out <= 0;
        end else begin
            valid_out <= 0;
            if (valid_in && !l1_busy) begin
                l1_busy <= 1; l1_tick <= 1;
                for (int i = 0; i < 5; i++) begin
                    l1_latched_I[i] <= win_I[i];
                    l1_latched_Q[i] <= win_Q[i];
                end
            end else if (l1_busy) begin
                if (l1_tick == 5) begin
                    l1_busy <= 0; valid_out <= 1;
                end else begin
                    l1_tick <= l1_tick + 1;
                end
            end
        end
    end

    // =========================================================================
    // Input mux: tick=2 presents group0 (tick=1 is ROM fetch — no accumulate).
    // =========================================================================
    logic signed [15:0] l1_in1, l1_in2, l1_in3;
    always_comb begin
        case (l1_tick)
            2: {l1_in1, l1_in2, l1_in3} = {l1_latched_I[0], l1_latched_I[1], l1_latched_I[2]};
            3: {l1_in1, l1_in2, l1_in3} = {l1_latched_I[3], l1_latched_I[4], l1_latched_Q[0]};
            4: {l1_in1, l1_in2, l1_in3} = {l1_latched_Q[1], l1_latched_Q[2], l1_latched_Q[3]};
            5: {l1_in1, l1_in2, l1_in3} = {l1_latched_Q[4], 16'sd0, 16'sd0};
            default: {l1_in1, l1_in2, l1_in3} = 48'd0;
        endcase
    end

    // =========================================================================
    // Per-neuron generate: ROM macro instantiation + MAC + ReLU output
    // =========================================================================
    genvar i;
    generate
        for (i = 0; i < 32; i++) begin : L1_MAC

            // -----------------------------------------------------------------
            // Weight address: presented at tick T → dout valid at tick T+1.
            // Clamped to 0 outside the active fetch window to avoid OOB reads.
            // -----------------------------------------------------------------
            logic [6:0] w_addr;
            always_comb begin
                if (l1_busy && l1_tick >= 1 && l1_tick <= 4)
                    w_addr = 7'((i*4) + (l1_tick - 1));
                else
                    w_addr = 7'd0;
            end

            // Weight ROM macro — 1-cycle synchronous read (black box to DC)
            logic [47:0] w_bus_sync;
            L1_W_ROM_MACRO u_l1_w_rom (
                .clk  (clk),
                .addr (w_addr),
                .dout (w_bus_sync)
            );

            // Bias ROM macro — address hardwired to neuron index i
            logic signed [15:0] bias_val;
            L1_b_ROM_MACRO u_l1_b_rom (
                .clk  (clk),
                .addr (5'(i)),
                .dout (bias_val)
            );

            // Partial products (weight packing: [47:32]=w0, [31:16]=w1, [15:0]=w2)
            logic signed [31:0] p1, p2, p3;
            assign p1 = l1_in1 * $signed(w_bus_sync[47:32]);
            assign p2 = l1_in2 * $signed(w_bus_sync[31:16]);
            assign p3 = l1_in3 * $signed(w_bus_sync[15:0]);

            // Accumulate from tick=2 (tick=1 is the fetch cycle)
            logic signed [39:0] acc;
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n)
                    acc <= 0;
                else if (valid_in && !l1_busy)
                    acc <= 0;
                else if (l1_busy && l1_tick >= 2)
                    acc <= (p1 + p2) + (p3 + acc);
            end

            // Fire at tick=5: acc holds groups 0..2, p1/p2/p3 = group3
            always_ff @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    l1_out[i] <= 0;
                end else if (l1_busy && l1_tick == 5) begin
                    logic signed [39:0] final_acc;
                    logic signed [39:0] tmp;
                    final_acc = (p1 + p2) + (p3 + acc);
                    tmp = (final_acc >>> 14) + bias_val;
                    if (tmp < 0) tmp = 0; // ReLU
                    if      (tmp > 32767)  l1_out[i] <= 32767;
                    else if (tmp < -32768) l1_out[i] <= -32768;
                    else                   l1_out[i] <= tmp[15:0];
                end
            end

        end
    endgenerate

endmodule
