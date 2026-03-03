// ============================================================================
// Testbench: neuron_compute — Full neuron vs C++ golden reference
// ============================================================================
`timescale 1ns/1ps

module tb_neuron_compute;

    localparam DATA_WIDTH  = 16;
    localparam ACC_WIDTH   = 64;
    localparam CLK_PERIOD  = 10;
    localparam N_INPUTS    = 3;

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

    neuron_compute u_dut (
        .clk(clk), .rst_n(rst_n),
        .a_in(a_in), .b_in(b_in),
        .acc_clear(acc_clear), .acc_en(acc_en),
        .bias(bias), .use_relu(use_relu),
        .acc_out(acc_out), .neuron_out(neuron_out)
    );

    initial clk = 0;
    always #(CLK_PERIOD/2) clk = ~clk;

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
                $display("[PASS] Test %0d: %0s | neuron_out=%0d (acc=%0d)",
                         test_num, test_name, neuron_out, acc_out);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] Test %0d: %0s | neuron_out=%0d (expected %0d, acc=%0d)",
                         test_num, test_name, neuron_out, expected, acc_out);
                fail_count = fail_count + 1;
            end
        end
    endtask

    // Run MAC loop: accumulate N_INPUTS products
    task run_mac;
        begin
            for (i = 0; i < N_INPUTS; i = i + 1) begin
                @(negedge clk);
                a_in      = inputs[i];
                b_in      = weights[i];
                acc_clear = (i == 0) ? 1'b1 : 1'b0;
                acc_en    = 1'b1;
                @(posedge clk);
            end
            // Stop MAC, let acc settle
            @(negedge clk);
            acc_en    = 0;
            acc_clear = 0;
            a_in      = 0;
            b_in      = 0;
            @(posedge clk);
            #1;
        end
    endtask

    initial begin
        $dumpfile("build/tb_neuron_compute.vcd");
        $dumpvars(0, tb_neuron_compute);
        $display("=== NEURON COMPUTE TESTBENCH ===");

        inputs[0]  = 16'sd16384;   weights[0] = 16'sd8192;
        inputs[1]  = -16'sd8192;   weights[1] = 16'sd16384;
        inputs[2]  = 16'sd4096;    weights[2] = -16'sd4096;

        rst_n=0; a_in=0; b_in=0; acc_clear=0; acc_en=0; bias=0; use_relu=1;
        @(posedge clk); @(posedge clk); rst_n=1; @(posedge clk);

        // ── Test 1: ReLU mode, positive result ──
        // acc = -16777216, shifted = -1024, biased = -1024 + 4096 = 3072
        // ReLU: positive → pass. Saturate: 3072 in range → 3072
        bias = 16'sd4096; use_relu = 1;
        run_mac();
        check_neuron(16'sd3072, "ReLU positive: bias=0.25");

        // ── Test 2: ReLU mode, negative → clamped to 0 ──
        // acc = -16777216, shifted = -1024, biased = -1024 + (-16384) = -17408
        // ReLU: negative → 0
        bias = -16'sd16384; use_relu = 1;
        run_mac();
        check_neuron(16'sd0, "ReLU clamped negative to 0");

        // ── Test 3: Linear mode, negative passes through ──
        // biased = -17408. Linear: pass through. Saturate: -17408 in range → -17408
        bias = -16'sd16384; use_relu = 0;
        run_mac();
        check_neuron(-16'sd17408, "Linear negative passes");

        // ── Test 4: Saturation positive overflow ──
        inputs[0] = 16'sd16384; inputs[1] = 16'sd16384; inputs[2] = 16'sd16384;
        weights[0] = 16'sd16384; weights[1] = 16'sd16384; weights[2] = 16'sd16384;
        // acc = 3 * (16384*16384) = 3 * 268435456 = 805306368
        // shifted = 805306368 >>> 14 = 49152
        // biased = 49152 + 0 = 49152 > 32767 → saturate to 32767
        bias = 16'sd0; use_relu = 1;
        run_mac();
        check_neuron(16'sd32767, "Positive saturation to 32767");

        // ── Test 5: Negative saturation ──
        inputs[0] = -16'sd16384; inputs[1] = -16'sd16384; inputs[2] = -16'sd16384;
        weights[0] = 16'sd16384; weights[1] = 16'sd16384; weights[2] = 16'sd16384;
        // acc = 3 * (-16384 * 16384) = -805306368
        // shifted = -49152
        // biased = -49152. Linear mode: pass. Saturate: -49152 < -32768 → -32768
        bias = 16'sd0; use_relu = 0;
        run_mac();
        check_neuron(-16'sd32768, "Negative saturation to -32768");

        $display("\n=================================");
        $display("NEURON COMPUTE: %0d PASSED, %0d FAILED out of %0d",
                 pass_count, fail_count, test_num);
        if (fail_count == 0) $display(">>> ALL TESTS PASSED <<<");
        else $display(">>> SOME TESTS FAILED <<<");
        $display("=================================");
        $finish;
    end
endmodule
