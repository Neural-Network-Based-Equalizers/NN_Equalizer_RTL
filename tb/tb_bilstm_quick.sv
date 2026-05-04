`timescale 1ns / 1ps
// Quick 1-sample testbench for BiLSTM-CNN Equalizer
module tb_bilstm_quick();

    logic clk = 0;
    logic rst_n = 0;
    logic valid_in = 0;
    logic seq_start = 0;
    logic signed [15:0] in_I, in_Q;
    logic signed [15:0] out_I, out_Q;
    logic out_valid, seq_done;

    bilstm_cnn_top DUT (
        .clk(clk), .rst_n(rst_n),
        .valid_in(valid_in), .in_I(in_I), .in_Q(in_Q),
        .seq_start(seq_start),
        .out_I(out_I), .out_Q(out_Q),
        .out_valid(out_valid), .seq_done(seq_done)
    );

    always #5 clk = ~clk;

    localparam SEQ_LEN = 81;
    localparam N_FEAT  = 2;
    localparam STIM_SIZE = 32400;  // full file

    logic signed [15:0] stim_mem [0:STIM_SIZE-1];
    int out_file;
    int out_cnt;

    initial begin
        $readmemh("hex_files_bilstm/input_stimuli.hex", stim_mem);
        out_file = $fopen("sim_data/rtl_bilstm_output.txt", "w");

        rst_n = 0; valid_in = 0; seq_start = 0;
        in_I = 0; in_Q = 0;
        repeat(10) @(posedge clk);
        rst_n = 1;
        repeat(5) @(posedge clk);

        $display("=== BiLSTM Quick Test: 1 Sample ===");
        $display("Time: %0t", $time);

        // Pulse seq_start
        seq_start = 1;
        @(posedge clk);
        seq_start = 0;
        @(posedge clk);

        // Feed 81 symbols
        for (int t = 0; t < SEQ_LEN; t++) begin
            valid_in = 1;
            in_I = stim_mem[t * N_FEAT];
            in_Q = stim_mem[t * N_FEAT + 1];
            @(posedge clk);
        end
        valid_in = 0;
        in_I = 0; in_Q = 0;

        $display("Input fed. Waiting for processing... Time: %0t", $time);

        // Wait for seq_done (with timeout)
        out_cnt = 0;
        fork
            begin
                repeat(20_000_000) @(posedge clk);
                $display("[TIMEOUT] at time %0t", $time);
            end
            begin
                wait(seq_done);
                $display("[DONE] at time %0t, outputs: %0d", $time, out_cnt);
            end
        join_any
        disable fork;

        repeat(10) @(posedge clk);
        $fclose(out_file);
        $display("=== Test Complete ===");
        $finish;
    end

    always @(posedge clk) begin
        if (out_valid) begin
            $fdisplay(out_file, "%0d %0d", out_I, out_Q);
            out_cnt = out_cnt + 1;
            if (out_cnt <= 5)
                $display("  Out[%0d]: I=%0d Q=%0d", out_cnt-1, out_I, out_Q);
        end
    end

endmodule
