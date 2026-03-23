`timescale 1ns / 1ps
module tb_debug();
    logic clk = 0, rst_n = 0;
    logic valid_in = 0;
    logic valid_out;
    logic signed [15:0] in_I, in_Q, out_I, out_Q;
    logic signed [15:0] stimuli_mem [0:3999];

    neural_eq_top_new DUT (.clk(clk), .rst_n(rst_n), .valid_in(valid_in),
        .in_I(in_I), .in_Q(in_Q), .out_I(out_I), .out_Q(out_Q), .valid_out(valid_out));
    always #5 clk = ~clk;

    initial begin
        for (int i=0; i<4000; i++) stimuli_mem[i] = 16'sd0;
        $readmemh("hex_files/input_stimuli.hex", stimuli_mem);
        rst_n = 0; in_I = 0; in_Q = 0; valid_in = 0;
        repeat(5) @(posedge clk); rst_n = 1;
        repeat(5) @(posedge clk);
        for (int i = 0; i < 10; i++) begin
            valid_in = 1; in_I = stimuli_mem[i*2]; in_Q = stimuli_mem[i*2+1];
            @(posedge clk); valid_in = 0;
            repeat(5) @(posedge clk);
        end
        repeat(50) @(posedge clk);
        $finish;
    end
    always @(posedge clk) begin
        if (DUT.v_l3) $display("DEBUG v_l3 out_I=%d out_Q=%d", DUT.out_I, DUT.out_Q);
    end
endmodule
