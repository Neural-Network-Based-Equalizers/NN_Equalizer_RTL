// ============================================================================
// Testbench: mac_unit — Tests against C++ golden reference values
// ============================================================================
`timescale 1ns/1ps

module tb_mac_unit;

    localparam DATA_WIDTH = 16;
    localparam ACC_WIDTH  = 64;
    localparam CLK_PERIOD = 10;
    localparam N_INPUTS   = 3;

    reg                          clk;
    reg                          rst_n;
    reg  signed [DATA_WIDTH-1:0] a_in;
    reg  signed [DATA_WIDTH-1:0] b_in;
    reg                          acc_clear;
    reg                          acc_en;
    wire signed [ACC_WIDTH-1:0]  acc_out;

    mac_unit u_dut (
        .clk(clk), .rst_n(rst_n),
        .a_in(a_in), .b_in(b_in),
        .acc_clear(acc_clear), .acc_en(acc_en),
        .acc_out(acc_out)
    );

    initial clk = 0;
    always #(CLK_PERIOD/2) clk = ~clk;

    reg signed [DATA_WIDTH-1:0] inputs  [0:N_INPUTS-1];
    reg signed [DATA_WIDTH-1:0] weights [0:N_INPUTS-1];

    integer pass_count = 0;
    integer fail_count = 0;
    integer test_num   = 0;

    task check_acc(input signed [ACC_WIDTH-1:0] expected, input [255:0] test_name);
        begin
            test_num = test_num + 1;
            if (acc_out === expected) begin
                $display("[PASS] Test %0d: %0s | acc=%0d", test_num, test_name, acc_out);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] Test %0d: %0s | acc=%0d (expected %0d) hex:%016h",
                         test_num, test_name, acc_out, expected, acc_out);
                fail_count = fail_count + 1;
            end
        end
    endtask

    integer i;

    initial begin
        $display("=== MAC UNIT TESTBENCH ===");

        inputs[0]  = 16'sd16384;  weights[0] = 16'sd8192;
        inputs[1]  = -16'sd8192;  weights[1] = 16'sd16384;
        inputs[2]  = 16'sd4096;   weights[2] = -16'sd4096;

        rst_n=0; a_in=0; b_in=0; acc_clear=0; acc_en=0;
        @(posedge clk); @(posedge clk); rst_n=1; @(posedge clk);

        // ── Test 1: Simple 3×5 ──
        @(negedge clk); a_in=16'sd3; b_in=16'sd5; acc_clear=1; acc_en=1;
        @(posedge clk); #1;
        @(negedge clk); acc_en=0; acc_clear=0;
        @(posedge clk); #1;
        check_acc(64'sd15, "Simple 3 x 5 = 15");

        // ── Test 2: Two products (3×5)+(4×6) = 39 ──
        @(negedge clk); a_in=16'sd3; b_in=16'sd5; acc_clear=1; acc_en=1;
        @(posedge clk);
        @(negedge clk); a_in=16'sd4; b_in=16'sd6; acc_clear=0;
        @(posedge clk); #1;
        @(negedge clk); acc_en=0;
        @(posedge clk); #1;
        check_acc(64'sd39, "Two products: 15 + 24 = 39");

        // ── Test 3: Negative: 3×(-5) = -15 ──
        @(negedge clk); a_in=16'sd3; b_in=-16'sd5; acc_clear=1; acc_en=1;
        @(posedge clk); #1;
        @(negedge clk); acc_en=0; acc_clear=0;
        @(posedge clk); #1;
        check_acc(-64'sd15, "Negative product: 3 x -5 = -15");

        // ── Test 4: Q1.14: 1.0 × 0.5 = 0.5 → 134217728 in Q2.28 ──
        @(negedge clk); a_in=16'sd16384; b_in=16'sd8192; acc_clear=1; acc_en=1;
        @(posedge clk); #1;
        @(negedge clk); acc_en=0; acc_clear=0;
        @(posedge clk); #1;
        check_acc(64'sd134217728, "Q1.14: 1.0 x 0.5");

        // ── Test 5: Full 3-product MAC ──
        // (1.0×0.5) + (-0.5×1.0) + (0.25×-0.25) = 0.5 - 0.5 - 0.0625 = -0.0625
        // = 134217728 + (-134217728) + (-16777216) = -16777216
        for (i = 0; i < N_INPUTS; i = i + 1) begin
            @(negedge clk);
            a_in      = inputs[i];
            b_in      = weights[i];
            acc_clear = (i == 0) ? 1'b1 : 1'b0;
            acc_en    = 1'b1;
            @(posedge clk);
        end
        #1;
        @(negedge clk); acc_en=0; acc_clear=0;
        @(posedge clk); #1;
        check_acc(-64'sd16777216, "3-product MAC: -0.0625 in Q2.28");

        // ── Test 6: acc_en=0 freezes ──
        @(negedge clk); a_in=16'sd100; b_in=16'sd100; acc_en=0;
        @(posedge clk); #1;
        check_acc(-64'sd16777216, "Accumulator frozen when acc_en=0");

        // ── Test 7: acc_clear starts fresh ──
        @(negedge clk); a_in=16'sd16384; b_in=16'sd16384; acc_clear=1; acc_en=1;
        @(posedge clk); #1;
        @(negedge clk); acc_en=0; acc_clear=0;
        @(posedge clk); #1;
        check_acc(64'sd268435456, "acc_clear fresh: 1.0 x 1.0 = 268435456");

        $display("\n==============================");
        $display("MAC UNIT: %0d PASSED, %0d FAILED out of %0d", pass_count, fail_count, test_num);
        if (fail_count == 0) $display(">>> ALL TESTS PASSED <<<");
        else $display(">>> SOME TESTS FAILED <<<");
        $display("==============================");
        $finish;
    end
endmodule
