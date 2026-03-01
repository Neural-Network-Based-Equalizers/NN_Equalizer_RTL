// ============================================================================
// Testbench: mac_unit
// ============================================================================
// Tests the MAC accumulator against C++ golden reference values.
//
// C++ reference formula:
//   accumulator = 0;  // implicit via acc_clear
//   for (i=0; i<N; i++) accumulator += (long long)input[i] * (long long)weight[i];
//
// Test Case: 3 inputs × 3 weights
//   inputs  = {16384, -8192, 4096}    → Q1.14: {1.0, -0.5, 0.25}
//   weights = {8192, 16384, -4096}    → Q1.14: {0.5,  1.0, -0.25}
//
//   Products (32-bit Q2.28):
//     p0 = 16384 * 8192   = 134217728   (1.0 × 0.5 = 0.5 in Q2.28)
//     p1 = -8192 * 16384  = -134217728  (-0.5 × 1.0 = -0.5 in Q2.28)
//     p2 = 4096 * -4096   = -16777216   (0.25 × -0.25 = -0.0625 in Q2.28)
//
//   Expected accumulator after 3 MAC cycles:
//     acc = 134217728 + (-134217728) + (-16777216) = -16777216
// ============================================================================
`timescale 1ns/1ps

module tb_mac_unit;

    localparam DATA_WIDTH = 16;
    localparam ACC_WIDTH  = 64;
    localparam PROD_WIDTH = 32;
    localparam FRAC_BITS  = 14;
    localparam CLK_PERIOD = 10;
    localparam N_INPUTS   = 3;

    // DUT signals
    reg                          clk;
    reg                          rst_n;
    reg  signed [DATA_WIDTH-1:0] a_in;
    reg  signed [DATA_WIDTH-1:0] b_in;
    reg                          acc_clear;
    reg                          acc_en;
    wire signed [ACC_WIDTH-1:0]  acc_out;

    // DUT instance
    mac_unit u_dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .a_in      (a_in),
        .b_in      (b_in),
        .acc_clear (acc_clear),
        .acc_en    (acc_en),
        .acc_out   (acc_out)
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

    task check_acc(input signed [ACC_WIDTH-1:0] expected, input [255:0] test_name);
        begin
            test_num = test_num + 1;
            if (acc_out === expected) begin
                $display("[PASS] Test %0d: %0s | acc_out=%0d (expected %0d)",
                         test_num, test_name, acc_out, expected);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] Test %0d: %0s | acc_out=%0d (expected %0d)",
                         test_num, test_name, acc_out, expected);
                fail_count = fail_count + 1;
            end
        end
    endtask

    integer i;

    initial begin
        $display("=== MAC UNIT TESTBENCH ===");

        // Initialize test data
        inputs[0]  = 16'sd16384;  // Q1.14: 1.0
        inputs[1]  = -16'sd8192;  // Q1.14: -0.5
        inputs[2]  = 16'sd4096;   // Q1.14: 0.25
        weights[0] = 16'sd8192;   // Q1.14: 0.5
        weights[1] = 16'sd16384;  // Q1.14: 1.0
        weights[2] = -16'sd4096;  // Q1.14: -0.25

        // Reset
        rst_n     = 0;
        a_in      = 0;
        b_in      = 0;
        acc_clear = 0;
        acc_en    = 0;
        @(posedge clk);
        @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // ── Test 1: MAC loop with 3 products ──
        $display("\n--- Test: Accumulate 3 products ---");

        for (i = 0; i < N_INPUTS; i = i + 1) begin
            a_in      = inputs[i];
            b_in      = weights[i];
            acc_clear = (i == 0) ? 1'b1 : 1'b0;
            acc_en    = 1'b1;
            @(posedge clk);
        end

        // Disable MAC, let acc settle
        acc_en    = 0;
        acc_clear = 0;
        a_in      = 0;
        b_in      = 0;
        @(negedge clk);   // Check mid-cycle after last posedge

        // Expected: 134217728 + (-134217728) + (-16777216) = -16777216
        check_acc(-64'sd16777216, "3-product MAC accumulation");

        // ── Test 2: Verify acc_clear works on a new neuron ──
        $display("\n--- Test: acc_clear resets for new neuron ---");
        // Do one MAC cycle with acc_clear=1 and a simple multiply
        a_in      = 16'sd16384;  // 1.0
        b_in      = 16'sd16384;  // 1.0
        acc_clear = 1'b1;
        acc_en    = 1'b1;
        @(posedge clk);

        acc_en    = 0;
        acc_clear = 0;
        @(negedge clk);

        // Expected: 1.0 × 1.0 = 16384*16384 = 268435456 (Q2.28)
        check_acc(64'sd268435456, "acc_clear starts fresh neuron");

        // ── Test 3: Accumulate 2 more products on top ──
        $display("\n--- Test: Continue accumulating ---");
        a_in      = 16'sd16384;  // 1.0
        b_in      = 16'sd16384;  // 1.0
        acc_clear = 1'b0;
        acc_en    = 1'b1;
        @(posedge clk);

        acc_en = 0;
        @(negedge clk);

        // Expected: 268435456 + 268435456 = 536870912
        check_acc(64'sd536870912, "Accumulated 2 × (1.0 × 1.0)");

        // ── Test 4: acc_en=0 should freeze accumulator ──
        $display("\n--- Test: acc_en=0 freezes accumulator ---");
        a_in   = 16'sd16384;
        b_in   = 16'sd16384;
        acc_en = 0;
        @(posedge clk);
        @(negedge clk);

        check_acc(64'sd536870912, "Accumulator frozen when acc_en=0");

        // Summary
        $display("\n==============================");
        $display("MAC UNIT: %0d PASSED, %0d FAILED out of %0d tests",
                 pass_count, fail_count, test_num);
        if (fail_count == 0)
            $display(">>> ALL TESTS PASSED <<<");
        else
            $display(">>> SOME TESTS FAILED <<<");
        $display("==============================");
        $finish;
    end

endmodule
