// ============================================================================
// Testbench: neuron_compute
// ============================================================================
// Full neuron test matching C++ golden reference:
//   dsp_mac_unit(inputs, weights, bias, neuron_idx=0, n_inputs=3, use_relu)
//
// Test Case:
//   inputs  = {16384, -8192, 4096}    → Q1.14: {1.0, -0.5, 0.25}
//   weights = {8192, 16384, -4096}    → Q1.14: {0.5,  1.0, -0.25}
//   bias    = 4096                    → Q1.14: 0.25
//
//   C++ computation:
//     acc = 0
//     acc += 16384 * 8192   = 134217728
//     acc += -8192 * 16384  = -134217728  → acc = 0
//     acc += 4096 * -4096   = -16777216   → acc = -16777216
//     acc = acc >> 14       = -16777216 >> 14 = -1024
//     acc += 4096 (bias)    = -1024 + 4096 = 3072
//     ReLU: 3072 > 0 → pass through
//     Saturate: 3072 in range → 3072
//     neuron_out = 3072     → Q1.14: ~0.1875
// ============================================================================
`timescale 1ns/1ps

module tb_neuron_compute;

    localparam DATA_WIDTH  = 16;
    localparam ACC_WIDTH   = 64;
    localparam FRAC_BITS   = 14;
    localparam CLK_PERIOD  = 10;
    localparam N_INPUTS    = 3;

    // DUT signals
    reg                          clk;
    reg                          rst_n;
    reg  signed [DATA_WIDTH-1:0] a_in;
    reg  signed [DATA_WIDTH-1:0] b_in;
    reg                          acc_clear;
    reg                          acc_en;
    reg  signed [DATA_WIDTH-1:0] bias;
    reg                          use_relu;
    wire signed [ACC_WIDTH-1:0]  acc_out;
    wire signed [DATA_WIDTH-1:0] neuron_out;

    // DUT instance
    neuron_compute u_dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .a_in       (a_in),
        .b_in       (b_in),
        .acc_clear  (acc_clear),
        .acc_en     (acc_en),
        .bias       (bias),
        .use_relu   (use_relu),
        .acc_out    (acc_out),
        .neuron_out (neuron_out)
    );

    // Clock
    initial clk = 0;
    always #(CLK_PERIOD/2) clk = ~clk;

    // Test data
    reg signed [DATA_WIDTH-1:0] inputs  [0:N_INPUTS-1];
    reg signed [DATA_WIDTH-1:0] weights [0:N_INPUTS-1];

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;
    integer i;

    task check_neuron(input signed [DATA_WIDTH-1:0] expected, input [255:0] test_name);
        begin
            test_num = test_num + 1;
            if (neuron_out === expected) begin
                $display("[PASS] Test %0d: %0s | neuron_out=%0d (expected %0d) | acc=%0d",
                         test_num, test_name, neuron_out, expected, acc_out);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] Test %0d: %0s | neuron_out=%0d (expected %0d) | acc=%0d",
                         test_num, test_name, neuron_out, expected, acc_out);
                fail_count = fail_count + 1;
            end
        end
    endtask

    task run_mac_loop;
        begin
            for (i = 0; i < N_INPUTS; i = i + 1) begin
                a_in      = inputs[i];
                b_in      = weights[i];
                acc_clear = (i == 0) ? 1'b1 : 1'b0;
                acc_en    = 1'b1;
                @(posedge clk);
            end
            // Stop MAC, apply bias
            acc_en    = 0;
            acc_clear = 0;
            a_in      = 0;
            b_in      = 0;
            #1; // Let combinational settle
        end
    endtask

    initial begin
        $display("=== NEURON COMPUTE TESTBENCH ===");

        // Initialize
        inputs[0]  = 16'sd16384;   // 1.0
        inputs[1]  = -16'sd8192;   // -0.5
        inputs[2]  = 16'sd4096;    // 0.25
        weights[0] = 16'sd8192;    // 0.5
        weights[1] = 16'sd16384;   // 1.0
        weights[2] = -16'sd4096;   // -0.25

        rst_n     = 0;
        a_in      = 0;
        b_in      = 0;
        acc_clear = 0;
        acc_en    = 0;
        bias      = 0;
        use_relu  = 1;

        @(posedge clk);
        @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // ── Test 1: ReLU mode, positive result ──
        $display("\n--- Test: ReLU, positive result (bias=0.25) ---");
        bias     = 16'sd4096;   // 0.25
        use_relu = 1;
        run_mac_loop();

        // acc = -16777216 (Q2.28)
        // shifted = -16777216 >>> 14 = -1024 (Q2.14 in 64b)
        // biased = -1024 + 4096 = 3072 (positive)
        // ReLU: positive → pass through
        // Saturate: 3072 in range → 3072
        check_neuron(16'sd3072, "ReLU positive result");

        @(posedge clk);

        // ── Test 2: ReLU mode, negative result → clamped to 0 ──
        $display("\n--- Test: ReLU, negative result (bias=-16384) ---");
        bias     = -16'sd16384;  // -1.0
        use_relu = 1;
        run_mac_loop();

        // acc = -16777216 (Q2.28)
        // shifted = -1024 (Q2.14 in 64b)
        // biased = -1024 + (-16384) = -17408 (negative)
        // ReLU: negative → 0
        // neuron_out = 0
        check_neuron(16'sd0, "ReLU clamped negative to 0");

        @(posedge clk);

        // ── Test 3: Linear mode, negative result passes through ──
        $display("\n--- Test: Linear, negative result passes (bias=-16384) ---");
        bias     = -16'sd16384;  // -1.0
        use_relu = 0;
        run_mac_loop();

        // Same as above but use_relu=0:
        // biased = -17408
        // Linear: pass through
        // Saturate: -17408 in range → -17408
        check_neuron(-16'sd17408, "Linear negative passes through");

        @(posedge clk);

        // ── Test 4: Saturation test — large positive overflow ──
        $display("\n--- Test: Saturation positive overflow ---");
        // Use large inputs: 1.0 × 1.0 three times = 3.0 in Q2.28
        inputs[0] = 16'sd16384;  inputs[1] = 16'sd16384;  inputs[2] = 16'sd16384;
        weights[0] = 16'sd16384; weights[1] = 16'sd16384; weights[2] = 16'sd16384;
        bias     = 16'sd0;
        use_relu = 1;
        run_mac_loop();

        // acc = 3 * (16384*16384) = 3 * 268435456 = 805306368
        // shifted = 805306368 >>> 14 = 49152 (3.0 in Q1.14)
        // biased = 49152
        // ReLU: positive → pass
        // Saturate: 49152 > 32767 → 32767
        check_neuron(16'sd32767, "Positive saturation to 32767");

        // Summary
        $display("\n=================================");
        $display("NEURON COMPUTE: %0d PASSED, %0d FAILED out of %0d tests",
                 pass_count, fail_count, test_num);
        if (fail_count == 0)
            $display(">>> ALL TESTS PASSED <<<");
        else
            $display(">>> SOME TESTS FAILED <<<");
        $display("=================================");
        $finish;
    end

endmodule
