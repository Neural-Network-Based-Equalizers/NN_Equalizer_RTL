// ============================================================================
// Testbench: relu_activation
// ============================================================================
// Tests ReLU and Linear activation modes:
//   - use_relu=1: positive passes through, negative becomes 0
//   - use_relu=0: all values pass through (linear)
// ============================================================================
`timescale 1ns/1ps

module tb_relu_activation;

    localparam ACC_WIDTH = 64;

    // DUT signals
    reg  signed [ACC_WIDTH-1:0] data_in;
    reg                         use_relu;
    wire signed [ACC_WIDTH-1:0] data_out;

    // DUT instance
    relu_activation u_dut (
        .data_in  (data_in),
        .use_relu (use_relu),
        .data_out (data_out)
    );

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check(input signed [ACC_WIDTH-1:0] expected, input [255:0] test_name);
        begin
            test_num = test_num + 1;
            if (data_out === expected) begin
                $display("[PASS] Test %0d: %0s | relu=%0b, in=%0d → out=%0d",
                         test_num, test_name, use_relu, data_in, data_out);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] Test %0d: %0s | relu=%0b, in=%0d → out=%0d (expected %0d)",
                         test_num, test_name, use_relu, data_in, data_out, expected);
                fail_count = fail_count + 1;
            end
        end
    endtask

    initial begin
        $display("=== RELU ACTIVATION TESTBENCH ===");

        // ── ReLU Mode (use_relu=1) ──
        use_relu = 1;

        // Test 1: Positive → pass through
        data_in = 64'sd12345;
        #1;
        check(64'sd12345, "ReLU: positive passes");

        // Test 2: Zero → pass through
        data_in = 64'sd0;
        #1;
        check(64'sd0, "ReLU: zero passes");

        // Test 3: Negative → clamp to 0
        data_in = -64'sd5000;
        #1;
        check(64'sd0, "ReLU: negative clamped");

        // Test 4: Large negative → clamp to 0
        data_in = -64'sd999999;
        #1;
        check(64'sd0, "ReLU: large negative clamped");

        // Test 5: -1 → clamp to 0
        data_in = -64'sd1;
        #1;
        check(64'sd0, "ReLU: -1 clamped");

        // ── Linear Mode (use_relu=0) ──
        use_relu = 0;

        // Test 6: Positive → pass through
        data_in = 64'sd12345;
        #1;
        check(64'sd12345, "Linear: positive passes");

        // Test 7: Negative → pass through (NO clamping)
        data_in = -64'sd5000;
        #1;
        check(-64'sd5000, "Linear: negative passes");

        // Test 8: Large negative → pass through
        data_in = -64'sd999999;
        #1;
        check(-64'sd999999, "Linear: large negative passes");

        // Test 9: Zero → pass through
        data_in = 64'sd0;
        #1;
        check(64'sd0, "Linear: zero passes");

        // Summary
        $display("=================================");
        $display("RELU ACTIVATION: %0d PASSED, %0d FAILED out of %0d tests",
                 pass_count, fail_count, test_num);
        if (fail_count == 0)
            $display(">>> ALL TESTS PASSED <<<");
        else
            $display(">>> SOME TESTS FAILED <<<");
        $display("=================================");
        $finish;
    end

endmodule
