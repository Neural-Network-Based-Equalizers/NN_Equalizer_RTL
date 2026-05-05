`timescale 1ns / 1ps
module tb_bilstm_1sample();
    logic clk = 0;
    logic rst_n = 0;
    logic valid_in = 0;
    logic seq_start = 0;
    logic signed [15:0] in_I, in_Q;
    logic signed [15:0] out_I, out_Q;
    logic out_valid;
    logic seq_done;

    bilstm_cnn_top DUT (
        .clk(clk), .rst_n(rst_n),
        .valid_in(valid_in),
        .in_I(in_I), .in_Q(in_Q),
        .seq_start(seq_start),
        .out_I(out_I), .out_Q(out_Q),
        .out_valid(out_valid),
        .seq_done(seq_done)
    );

    always #5 clk = ~clk;

    localparam NUM_SAMPLES = 1;
    localparam SEQ_LEN     = 81;
    localparam N_FEAT      = 2;
    localparam STIM_SIZE   = SEQ_LEN * N_FEAT;
    logic signed [15:0] stim_mem [0:STIM_SIZE-1];

    initial begin
        $readmemh("hex_files_bilstm/input_stimuli.hex", stim_mem);
        rst_n = 0;
        #100 rst_n = 1;
        #100;
        
        $display("[%0t] Starting Sample 0", $time);
        seq_start = 1;
        @(posedge clk);
        seq_start = 0;
        @(posedge clk);

        for (int t = 0; t < SEQ_LEN; t++) begin
            valid_in = 1;
            in_I = stim_mem[t * 2 + 0];
            in_Q = stim_mem[t * 2 + 1];
            @(posedge clk);
        end
        valid_in = 0;
        
        $display("[%0t] Input finished, waiting for seq_done...", $time);
        wait(seq_done);
        $display("[%0t] Sample 0 DONE!", $time);
        #100;
        $finish;
    end

    always @(posedge clk) begin
        if (out_valid) begin
            $display("[%0t] OUTPUT: %d %d", $time, out_I, out_Q);
        end
    end
endmodule
