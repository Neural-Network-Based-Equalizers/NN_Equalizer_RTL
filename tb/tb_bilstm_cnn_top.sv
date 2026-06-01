`timescale 1ns / 1ps
// =============================================================================
//  TESTBENCH — BiLSTM + CNN Equalizer (V2)
//
//  Loads input_stimuli.hex (32400 values = 200 samples × 81 × 2)
//  Feeds 81 symbols per sample, collects 61 output pairs per sample.
//  Writes RTL outputs to rtl_bilstm_output.txt for comparison with golden model.
// =============================================================================
module tb_bilstm_cnn_top();

    logic clk = 0;
    logic rst_n = 0;
    logic valid_in = 0;
    logic seq_start = 0;
    logic signed [15:0] in_I, in_Q;
    logic signed [15:0] out_I, out_Q;
    logic out_valid;
    logic seq_done;

    // DUT
    bilstm_cnn_top DUT (
        .clk(clk), .rst_n(rst_n),
        .valid_in(valid_in),
        .in_I(in_I), .in_Q(in_Q),
        .seq_start(seq_start),
        .out_I(out_I), .out_Q(out_Q),
        .out_valid(out_valid),
        .seq_done(seq_done)
    );

    // Clock: 10ns period (100 MHz)
    always #5 clk = ~clk;

    // Stimuli memory
    localparam NUM_SAMPLES = 200;
    localparam SEQ_LEN     = 81;
    localparam N_FEAT      = 2;
    localparam STIM_SIZE   = NUM_SAMPLES * SEQ_LEN * N_FEAT;  // 32400

    logic signed [15:0] stim_mem [0:STIM_SIZE-1];

    // Expected outputs (for comparison)
    localparam OUT_LEN     = 61;
    localparam EXP_SIZE    = NUM_SAMPLES * OUT_LEN * N_FEAT;   // 24400
    logic signed [15:0] exp_mem [0:EXP_SIZE-1];

    int out_file;
    int sample_idx;
    int out_cnt;        // counts output symbols within one sample
    int total_outputs;
    int match_cnt;
    int mismatch_cnt;

    initial begin
        // Load stimuli and expected outputs
        $readmemh("hex_files_bilstm/input_stimuli.hex", stim_mem);
        $readmemh("hex_files_bilstm/expected_outputs.hex", exp_mem);

        out_file = $fopen("sim_data/weights_bilstm/rtl_bilstm_output.txt", "w");
        if (out_file == 0) begin
            $display("[ERR] Cannot open output file");
            $finish;
        end

        total_outputs = 0;
        match_cnt     = 0;
        mismatch_cnt  = 0;
        out_cnt       = 0;
        sample_idx    = 0;

        // Reset
        rst_n = 0;
        in_I = 0; in_Q = 0;
        valid_in = 0; seq_start = 0;
        repeat(10) @(posedge clk);
        rst_n = 1;
        repeat(5) @(posedge clk);

        `ifndef CLEAN_OUTPUT
        $display("=============================================================");
        $display("  BiLSTM+CNN Equalizer RTL Testbench V2");
        $display("  Samples: %0d, Seq: %0d, Out: %0d", NUM_SAMPLES, SEQ_LEN, OUT_LEN);
        $display("=============================================================");
        `endif

        // Process each sample
        for (sample_idx = 0; sample_idx < NUM_SAMPLES; sample_idx++) begin
            // Pulse seq_start
            seq_start = 1;
            @(posedge clk);
            seq_start = 0;
            @(posedge clk);

            // Feed 81 symbols
            for (int t = 0; t < SEQ_LEN; t++) begin
                valid_in = 1;
                in_I = stim_mem[sample_idx * SEQ_LEN * N_FEAT + t * N_FEAT + 0];
                in_Q = stim_mem[sample_idx * SEQ_LEN * N_FEAT + t * N_FEAT + 1];
                @(posedge clk);
            end
            valid_in = 0;
            in_I = 0; in_Q = 0;

            // Wait for seq_done
            out_cnt = 0;
            fork
                begin
                    // Timeout: 10M cycles per sample should be plenty
                    repeat(10_000_000) @(posedge clk);
                    $display("[ERR] Sample %0d: TIMEOUT!", sample_idx);
                end
                begin
                    wait(seq_done);
                end
            join_any
            disable fork;

            @(posedge clk);

            if (out_cnt != OUT_LEN) begin
                $display("[ERR] Sample %0d: Produced %0d outputs (expected %0d)", sample_idx, out_cnt, OUT_LEN);
            end

            `ifndef CLEAN_OUTPUT
            if ((sample_idx + 1) % 10 == 0 || sample_idx == 0)
                $display("  [%0d/%0d] done", sample_idx + 1, NUM_SAMPLES);
            `endif

        end

        $fclose(out_file);
        `ifndef CLEAN_OUTPUT
        $display("=============================================================");
        $display("  Total outputs:  %0d (Expected: %0d)", total_outputs, NUM_SAMPLES*OUT_LEN);
        $display("  Matches:        %0d", match_cnt);
        $display("  Mismatches:     %0d", mismatch_cnt);
        $display("  Match rate:     %.2f%%", 100.0 * match_cnt / (match_cnt + mismatch_cnt > 0 ? match_cnt + mismatch_cnt : 1));
        $display("  Output file:    sim_data/weights_bilstm/rtl_bilstm_output.txt");
        $display("=============================================================");
        `endif

        $finish;
    end

    // Capture outputs
    always @(posedge clk) begin
        if (seq_done) $display("[%0t] TB: seq_done detected for sample %0d, out_cnt=%0d", $time, sample_idx, out_cnt);
        if (out_valid) begin
            $fdisplay(out_file, "%0d %0d", out_I, out_Q);
            if (sample_idx == 1) $display("[%0t] TB: out_valid for sample 1, out_cnt=%0d", $time, out_cnt);

            
            // Compare with expected using blocking assignments
            begin
                int exp_idx;
                exp_idx = sample_idx * OUT_LEN * N_FEAT + out_cnt * N_FEAT;
                if (out_cnt < OUT_LEN && exp_idx + 1 < EXP_SIZE) begin
                    if (out_I == exp_mem[exp_idx] && out_Q == exp_mem[exp_idx+1])
                        match_cnt = match_cnt + 1;
                    else
                        mismatch_cnt = mismatch_cnt + 1;
                end
            end
            
            total_outputs = total_outputs + 1;
            out_cnt = out_cnt + 1;
        end
    end

endmodule
