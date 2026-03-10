// ============================================================================
// Top-Level Testbench: tb_neural_equalizer_top.sv
// ============================================================================
// Validates the neural_equalizer_top module against golden reference data.
// Reads input stimuli from `data/stimuli/input_symbols.txt`.
// Compares outputs against `data/stimuli/expected_outputs.txt`.
// ============================================================================

`timescale 1ns/1ps

module tb_neural_equalizer_top;

    // Clock and Reset
    logic clk;
    logic rst_n;
    
    // Inputs
    logic        symbol_valid;
    logic [15:0] s_in_re;
    logic [15:0] s_in_im;
    
    // Outputs
    logic [15:0] i_out;
    logic [15:0] q_out;
    logic        valid_out;

    // Instantiate the DUT
    neural_equalizer_top dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .symbol_valid (symbol_valid),
        .s_in_re      (s_in_re),
        .s_in_im      (s_in_im),
        .i_out        (i_out),
        .q_out        (q_out),
        .valid_out    (valid_out)
    );

    // Clock Generation (100 MHz)
    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    // File I/O
    integer fd_in, fd_out;
    logic signed [15:0] test_re, test_im;
    logic signed [15:0] exp_i, exp_q;
    
    // Error tracking
    integer errors = 0;
    integer tests  = 0;
    int timeout_cnt;

    // Test Sequence
    logic eof_reached;
    initial begin
        eof_reached = 0;
        $dumpfile("build/dump.vcd");
        $dumpvars(0, tb_neural_equalizer_top);

        $display("========================================");
        $display("========================================");
        $display("Starting neural equalizer simulation...");
        $display("========================================");
        
        #1;

        rst_n = 0;
        symbol_valid = 0;
        s_in_re = 0;
        s_in_im = 0;
        
        #20 rst_n = 1;
        #10;
        
        // Open files
        fd_in  = $fopen("d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/data/stimuli/input_symbols_hex.txt", "r");
        fd_out = $fopen("d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/data/stimuli/expected_outputs_hex.txt", "r");
        
        if (fd_in == 0 || fd_out == 0) begin
            $display("ERROR: Could not open test vectors.");
            $finish;
        end
        
        // Push 5 symbols to fill the window initially
        for (int i=0; i<5; i++) begin
            if ($fscanf(fd_in, "%h %h\n", test_re, test_im) == 2) begin
                @(posedge clk);
                symbol_valid <= 1;
                s_in_re      <= test_re;
                s_in_im      <= test_im;
                @(posedge clk);
                symbol_valid <= 0;
                
                // Wait for FSM to return to IDLE (max 1500 cycles for time-multiplexed datapath)
                timeout_cnt = 0;
                while (valid_out !== 1'b1 && timeout_cnt < 2000) begin
                    @(posedge clk);
                    timeout_cnt++;
                end
                
                // Wait to make sure output pulse clears
                repeat(5) @(posedge clk);
            end
        end
        
        // Now compare the first output
        if ($fscanf(fd_out, "%h %h\n", exp_i, exp_q) == 2) begin
            tests++;
            if (i_out !== exp_i || q_out !== exp_q) begin
                $display("Mismatch at test %0d! Expected: I=%0h, Q=%0h | Got: I=%0h, Q=%0h", 
                          tests, exp_i, exp_q, i_out, q_out);
                errors++;
            end else begin
                $display("Test %0d PASS.", tests);
            end
        end

        // Run remaining stimuli in the file
        while (!$feof(fd_in) && !eof_reached) begin
            if ($fscanf(fd_in, "%h %h\n", test_re, test_im) == 2) begin
                @(posedge clk);
                symbol_valid <= 1;
                s_in_re      <= test_re;
                s_in_im      <= test_im;
                @(posedge clk);
                symbol_valid <= 0;
                
                // Wait for output valid
                timeout_cnt = 0;
                while (valid_out !== 1'b1 && timeout_cnt < 2000) begin
                    @(posedge clk);
                    timeout_cnt++;
                end

                if (timeout_cnt >= 2000) begin
                    $display("ERROR: Timeout waiting for valid_out on test %0d", tests+1);
                    $finish;
                end
                
                // Read expected output
                if ($fscanf(fd_out, "%h %h\n", exp_i, exp_q) == 2) begin
                    tests++;
                    
                    if ($isunknown(i_out) || $isunknown(q_out)) begin
                       $display("X DETECTED! IN: test_re=%h test_im=%h | OUT: i_out=%h q_out=%h", test_re, test_im, i_out, q_out);
                    end
                    
                    // Tolerance could be added here if there are rounding diffs, 
                    // but fixed-point should match exactly.
                    if (i_out !== exp_i || q_out !== exp_q) begin
                        $display("Mismatch at test %0d! Expected: I=%0h, Q=%0h | Got: I=%0h, Q=%0h", 
                                  tests, exp_i, exp_q, i_out, q_out);
                        errors++;
                    end else begin
                        $display("Test %0d PASS.", tests);
                    end
                end
                
                // Wait for FSM to return to IDLE
                repeat(5) @(posedge clk); 
            end else begin
                // If fscanf didn't return 2 (e.g. blank line at end of file), terminate loop.
                eof_reached = 1;
            end
        end
        
        $display("Simulation Complete. Tests: %0d, Errors: %0d", tests, errors);
        $finish;
    end

    // Timeout watchdog
    initial begin
        #1000000;
        $display("ERROR: Simulation timeout.");
        $finish;
    end

endmodule
