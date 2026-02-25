`timescale 1ns / 1ps

module tb_mac_unit;

    import fixed_point_pkg::*;

    // Signals
    logic                      clk;
    logic                      rst_n;
    logic                      clr_acc;
    logic                      en_mac;
    logic                      load_bias;
    logic                      relu_en;
    logic signed [15:0]        a;
    logic signed [15:0]        b;
    logic signed [15:0]        bias;
    logic signed [15:0]        out;
    logic                      out_valid;

    // DUT Instance
    mac_unit dut (
        .clk(clk),
        .rst_n(rst_n),
        .clr_acc(clr_acc),
        .en_mac(en_mac),
        .load_bias(load_bias),
        .relu_en(relu_en),
        .a(a),
        .b(b),
        .bias(bias),
        .out(out),
        .out_valid(out_valid)
    );

    // Clock Generation
    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    // Test Procedure
    initial begin
        // Initialize
        rst_n = 0;
        clr_acc = 0;
        en_mac = 0;
        load_bias = 0;
        relu_en = 0;
        a = 0;
        b = 0;
        bias = 0;

        // Reset
        rst_n = 0;
        #20;
        @(negedge clk);
        rst_n = 1;

        // Test 1: Basic MAC
        // 1.0 * 1.0 = 1.0 (in Q1.14)
        // 1.0 in Q1.14 is 16384 (1 << 14)
        // Expected result: 16384

        @(negedge clk);
        clr_acc = 1;
        @(negedge clk);
        clr_acc = 0;
        en_mac = 1;
        a = 16'd16384; // 1.0
        b = 16'd16384; // 1.0
        @(negedge clk);
        en_mac = 0;
        load_bias = 1;
        bias = 0;
        relu_en = 1;
        @(negedge clk);
        load_bias = 0;

        @(posedge clk); // Wait for output latch
        #1; // Small delay to ensure output is stable

        // Check result
        if (out == 16'd16384)
            $display("Test 1 Passed: 1.0 * 1.0 = 1.0");
        else
            $error("Test 1 Failed: Expected 16384, Got %d", out);

        // Test 2: Accumulation
        // 0.5 * 0.5 + 0.5 * 0.5 = 0.25 + 0.25 = 0.5
        // 0.5 in Q1.14 is 8192
        // Expected: 8192

        @(negedge clk);
        clr_acc = 1;
        @(negedge clk);
        clr_acc = 0;
        en_mac = 1;
        a = 16'd8192; // 0.5
        b = 16'd8192; // 0.5
        @(negedge clk);
        // Accumulate second time
        a = 16'd8192; // 0.5
        b = 16'd8192; // 0.5
        @(negedge clk);
        en_mac = 0;
        load_bias = 1;
        bias = 0;
        relu_en = 1;
        @(negedge clk);
        load_bias = 0;

        @(posedge clk);
        #1;

        if (out == 16'd8192)
            $display("Test 2 Passed: 0.5*0.5 + 0.5*0.5 = 0.5");
        else
            $error("Test 2 Failed: Expected 8192, Got %d", out);

        // Test 3: Bias and ReLU
        // -1.0 * 1.0 = -1.0
        // Bias = 0.5
        // Result = -0.5
        // ReLU -> 0

        @(negedge clk);
        clr_acc = 1;
        @(negedge clk);
        clr_acc = 0;
        en_mac = 1;
        a = -16'd16384; // -1.0
        b = 16'd16384;  // 1.0
        @(negedge clk);
        en_mac = 0;
        load_bias = 1;
        bias = 16'd8192; // 0.5
        relu_en = 1;
        @(negedge clk);
        load_bias = 0;

        @(posedge clk);
        #1;

        if (out == 0)
            $display("Test 3 Passed: ReLU clipped negative result");
        else
            $error("Test 3 Failed: Expected 0, Got %d", out);

        // Test 4: Saturation
        // Large inputs -> Overflow 16-bit range
        // 2.0 * 2.0 = 4.0 (saturation max is almost 2.0)
        // Q1.14 range is [-2, 2) roughly.
        // Let's try to saturate positive.
        // 1.5 * 1.5 = 2.25 -> Saturate to MAX_VAL

        // 1.5 = 24576

        @(negedge clk);
        clr_acc = 1;
        @(negedge clk);
        clr_acc = 0;
        en_mac = 1;
        a = 16'd24576; // 1.5
        b = 16'd24576; // 1.5
        @(negedge clk);
        en_mac = 0;
        load_bias = 1;
        bias = 0;
        relu_en = 1;
        @(negedge clk);
        load_bias = 0;

        @(posedge clk);
        #1;

        if (out == MAX_VAL)
            $display("Test 4 Passed: Saturation to MAX_VAL");
        else
            $error("Test 4 Failed: Expected %d, Got %d", MAX_VAL, out);

        $finish;
    end

endmodule
