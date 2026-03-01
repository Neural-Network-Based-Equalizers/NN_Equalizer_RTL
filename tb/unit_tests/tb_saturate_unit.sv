// ============================================================================
// Testbench: saturate_unit
// ============================================================================
// Tests saturation of 64-bit → 16-bit with edge cases:
//   1. Value in range (no clipping)
//   2. Positive overflow → +32767
//   3. Negative overflow → -32768
//   4. Boundary values (exactly ±32767/32768)
//   5. Zero
// ============================================================================
`timescale 1ns/1ps

module tb_saturate_unit;

    // Import parameters
    localparam DATA_WIDTH = 16;
    localparam ACC_WIDTH  = 64;
    localparam MAX_VAL    = 32767;
    localparam MIN_VAL    = -32768;

    // DUT signals
    reg  signed [ACC_WIDTH-1:0]  data_in;
    wire signed [DATA_WIDTH-1:0] data_out;

    // DUT instance
    saturate_unit u_dut (
        .data_in  (data_in),
        .data_out (data_out)
    );

    // Test tracking
    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check(input signed [DATA_WIDTH-1:0] expected, input [255:0] test_name);
        begin
            test_num = test_num + 1;
            if (data_out === expected) begin
                $display("[PASS] Test %0d: %0s | in=%0d → out=%0d (expected %0d)",
                         test_num, test_name, data_in, data_out, expected);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] Test %0d: %0s | in=%0d → out=%0d (expected %0d)",
                         test_num, test_name, data_in, data_out, expected);
                fail_count = fail_count + 1;
            end
        end
    endtask

    initial begin
        $display("=== SATURATE UNIT TESTBENCH ===");

        // Test 1: Zero
        data_in = 64'sd0;
        #1;
        check(16'sd0, "Zero input");

        // Test 2: Small positive (in range)
        data_in = 64'sd1000;
        #1;
        check(16'sd1000, "Small positive");

        // Test 3: Small negative (in range)
        data_in = -64'sd500;
        #1;
        check(-16'sd500, "Small negative");

        // Test 4: Exactly +32767 (MAX)
        data_in = 64'sd32767;
        #1;
        check(16'sd32767, "Exact MAX_VAL");

        // Test 5: Exactly -32768 (MIN)
        data_in = -64'sd32768;
        #1;
        check(-16'sd32768, "Exact MIN_VAL");

        // Test 6: Positive overflow → saturate to +32767
        data_in = 64'sd100000;
        #1;
        check(16'sd32767, "Positive overflow");

        // Test 7: Large positive overflow
        data_in = 64'sd999999999;
        #1;
        check(16'sd32767, "Large positive overflow");

        // Test 8: Negative overflow → saturate to -32768
        data_in = -64'sd100000;
        #1;
        check(-16'sd32768, "Negative overflow");

        // Test 9: Large negative overflow
        data_in = -64'sd999999999;
        #1;
        check(-16'sd32768, "Large negative overflow");

        // Test 10: +32766 (one below max, in range)
        data_in = 64'sd32766;
        #1;
        check(16'sd32766, "MAX-1 in range");

        // Test 11: -32767 (one above min, in range)
        data_in = -64'sd32767;
        #1;
        check(-16'sd32767, "MIN+1 in range");

        // Test 12: +32768 (one above max, should saturate)
        data_in = 64'sd32768;
        #1;
        check(16'sd32767, "MAX+1 saturates");

        // Test 13: -32769 (one below min, should saturate)
        data_in = -64'sd32769;
        #1;
        check(-16'sd32768, "MIN-1 saturates");

        // Summary
        $display("================================");
        $display("SATURATE UNIT: %0d PASSED, %0d FAILED out of %0d tests",
                 pass_count, fail_count, test_num);
        if (fail_count == 0)
            $display(">>> ALL TESTS PASSED <<<");
        else
            $display(">>> SOME TESTS FAILED <<<");
        $display("================================");
        $finish;
    end

endmodule
