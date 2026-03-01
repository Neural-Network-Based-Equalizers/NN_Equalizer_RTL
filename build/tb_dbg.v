`timescale 1ns/1ps
module tb_debug;
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst_n, acc_en, acc_clear;
    reg signed [15:0] a, b;
    wire signed [63:0] acc;

    mac_unit dut(
        .clk(clk), .rst_n(rst_n),
        .a_in(a), .b_in(b),
        .acc_clear(acc_clear), .acc_en(acc_en),
        .acc_out(acc)
    );

    initial begin
        rst_n=0; a=0; b=0; acc_en=0; acc_clear=0;
        #20; rst_n=1;

        // Setup on negedge, sample on posedge
        // Cycle 0: 3*5=15, clear
        @(negedge clk);
        a=16'sd3; b=16'sd5; acc_clear=1; acc_en=1;
        @(posedge clk); #1;
        $display("Cyc0 posedge+1: acc=%0d hex=%016h (expect 15)", acc, acc);

        // Cycle 1: 4*6=24, accumulate with acc_clear=0
        @(negedge clk);
        a=16'sd4; b=16'sd6; acc_clear=0; acc_en=1;
        @(posedge clk); #1;
        $display("Cyc1 posedge+1: acc=%0d hex=%016h (expect 39)", acc, acc);

        // Cycle 2: 2*3=6, accumulate
        @(negedge clk);
        a=16'sd2; b=16'sd3; acc_clear=0; acc_en=1;
        @(posedge clk); #1;
        $display("Cyc2 posedge+1: acc=%0d hex=%016h (expect 45)", acc, acc);

        // Disable and check frozen
        @(negedge clk);
        acc_en=0; a=0; b=0;
        @(posedge clk); #1;
        $display("Frozen: acc=%0d hex=%016h (expect 45)", acc, acc);

        // New neuron with clear
        @(negedge clk);
        a=16'sd10; b=16'sd10; acc_clear=1; acc_en=1;
        @(posedge clk); #1;
        $display("New neuron: acc=%0d hex=%016h (expect 100)", acc, acc);

        $finish;
    end
endmodule
