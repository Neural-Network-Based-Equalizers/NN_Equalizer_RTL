// ============================================================================
// Top-Level Testbench: tb_neural_equalizer_top.sv  [FIXED - QAM Decision]
// ============================================================================
// Validates the neural_equalizer_top against the true QAM target symbols.
//
// KEY CHANGE from original:
//   Instead of exact hex comparison, this testbench decodes the RTL Q1.14
//   output to a QAM symbol using a nearest-neighbor decision, then compares
//   the decoded symbol to the target. This gives a meaningful accuracy metric.
//
// Decision boundaries (in Q1.14 integer units):
//   RTL val < -6554  →  decoded = -3   (boundary = -2.0V × 16384/5)
//   RTL val <     0  →  decoded = -1
//   RTL val < +6554  →  decoded = +1
//   RTL val ≥ +6554  →  decoded = +3
//
// Outputs:
//   - Symbol Accuracy (%)
//   - Symbol Error Rate (SER)
//   - Bit Error Rate (BER) using Gray coding: -3→00, -1→01, +1→11, +3→10
//   - build/rtl_outputs.txt  (raw hex RTL outputs for Python compare_outputs.py)
// ============================================================================

`timescale 1ns/1ps

module tb_neural_equalizer_top;

    // -------------------------------------------------------------------------
    // DUT signals
    // -------------------------------------------------------------------------
    logic        clk;
    logic        rst_n;
    logic        symbol_valid;
    logic [15:0] s_in_re;
    logic [15:0] s_in_im;
    logic [15:0] i_out;
    logic [15:0] q_out;
    logic        valid_out;

    // -------------------------------------------------------------------------
    // DUT instance
    // -------------------------------------------------------------------------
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

    // Clock 100 MHz
    initial clk = 0;
    always #5 clk = ~clk;

    // -------------------------------------------------------------------------
    // QAM hard-decision function (Q1.14 → nearest {-3,-1,+1,+3})
    // Boundary:  ±2.0 V  →  ±(2/5 × 16384) = ±6554 in Q1.14
    // -------------------------------------------------------------------------
    function automatic signed [15:0] qam_decide (input signed [15:0] v);
        signed [31:0] v5;
        // Multiply by 5 to convert from "divided by 5" domain back to voltage
        // then compare to ±2×16384 boundaries
        v5 = 32'($signed(v)) * 32'sd5;
        if      (v5 < -32'sd32768) return -16'sd3;
        else if (v5 <   32'sd0)    return -16'sd1;
        else if (v5 <  32'sd32768) return  16'sd1;
        else                        return  16'sd3;
    endfunction

    // -------------------------------------------------------------------------
    // Gray code (2-bit) for BER calculation
    // -------------------------------------------------------------------------
    function automatic [1:0] gray2 (input signed [15:0] sym);
        case (sym)
            -16'sd3: return 2'b00;
            -16'sd1: return 2'b01;
             16'sd1: return 2'b11;
             16'sd3: return 2'b10;
            default: return 2'b00;
        endcase
    endfunction

    function automatic integer bit_errors_2 (input [1:0] a, b);
        logic [1:0] xr;
        xr = a ^ b;
        return int'(xr[0]) + int'(xr[1]);
    endfunction

    // -------------------------------------------------------------------------
    // Counters and file handles
    // -------------------------------------------------------------------------
    integer fd_in, fd_out, fd_rtl;
    integer input_count = 0;
    integer tests       = 0;
    integer sym_correct = 0;
    integer sym_errors  = 0;
    integer total_bit_errors = 0;
    integer total_bits       = 0;
    int     timeout_cnt;
    logic   eof_reached;

    logic signed [15:0] test_re, test_im;
    logic signed [15:0] exp_i, exp_q;
    logic signed [15:0] dec_i, dec_q;

    // -------------------------------------------------------------------------
    // Main test sequence
    // -------------------------------------------------------------------------
    initial begin
        eof_reached  = 0;
        $dumpfile("build/dump.vcd");
        $dumpvars(0, tb_neural_equalizer_top);

        $display("=====================================================");
        $display("  NN EQUALIZER RTL SIMULATION  [QAM Decision Mode]");
        $display("  Q1.14 output → nearest {-3,-1,+1,+3} vs target");
        $display("=====================================================");

        // Reset
        rst_n        = 0;
        symbol_valid = 0;
        s_in_re      = 0;
        s_in_im      = 0;
        #20 rst_n = 1;
        #10;

        // Open files
        fd_in  = $fopen("d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/data/stimuli/input_symbols_hex.txt",  "r");
        fd_out = $fopen("d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/data/stimuli/target_voltages_hex.txt", "r");
        fd_rtl = $fopen("d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/build/rtl_outputs.txt",               "w");

        if (fd_in == 0 || fd_out == 0) begin
            $display("ERROR: Could not open stimulus files.");
            $finish;
        end

        // ── Feed symbols and collect outputs ──────────────────────────────────
        while (!$feof(fd_in) && !eof_reached) begin
            if ($fscanf(fd_in, "%h %h\n", test_re, test_im) == 2) begin
                input_count++;

                // Present symbol to DUT for one clock
                @(posedge clk);
                symbol_valid <= 1;
                s_in_re      <= test_re;
                s_in_im      <= test_im;
                @(posedge clk);
                symbol_valid <= 0;

                // Wait for valid_out
                timeout_cnt = 0;
                while (valid_out !== 1'b1 && timeout_cnt < 2000) begin
                    @(posedge clk);
                    timeout_cnt++;
                end
                if (timeout_cnt >= 2000) begin
                    $display("TIMEOUT at input %0d", input_count);
                    $finish;
                end

                // Every 5th symbol: compare with QAM decision
                if (input_count % 5 == 0) begin
                    if ($fscanf(fd_out, "%h %h\n", exp_i, exp_q) == 2) begin
                        tests++;

                        // Log raw Q1.14 RTL output (for Python compare_outputs.py)
                        $fdisplay(fd_rtl, "%0h %0h", i_out, q_out);

                        // Also tag for plot_rtl_output.py legacy format
                        $display("RTL_OUT: I=%0h Q=%0h", i_out, q_out);

                        if ($isunknown(i_out) || $isunknown(q_out)) begin
                            $display("[%0d] X-STATE: i=%h q=%h", tests, i_out, q_out);
                        end else begin
                            // ── QAM Decision ──────────────────────────────────
                            dec_i = qam_decide(i_out);
                            dec_q = qam_decide(q_out);

                            // ── BER (Gray-coded) ──────────────────────────────
                            total_bit_errors +=
                                bit_errors_2(gray2(dec_i), gray2(exp_i)) +
                                bit_errors_2(gray2(dec_q), gray2(exp_q));
                            total_bits += 4;

                            // ── Symbol comparison ─────────────────────────────
                            if (dec_i === exp_i && dec_q === exp_q) begin
                                sym_correct++;
                                if (tests <= 20 || tests % 100 == 0)
                                    $display("[%0d] PASS | Q14=(%0h,%0h) Dec=(%0d,%0d) Tgt=(%0d,%0d)",
                                             tests, i_out, q_out, dec_i, dec_q, exp_i, exp_q);
                            end else begin
                                sym_errors++;
                                if (tests <= 20 || tests % 100 == 0)
                                    $display("[%0d] FAIL | Q14=(%0h,%0h) Dec=(%0d,%0d) Tgt=(%0d,%0d)",
                                             tests, i_out, q_out, dec_i, dec_q, exp_i, exp_q);
                            end
                        end

                    end else begin
                        eof_reached = 1;
                    end
                end

                repeat(5) @(posedge clk);  // Allow FSM to return to IDLE
            end else begin
                eof_reached = 1;
            end
        end

        $fclose(fd_rtl);

        // ── Final report ─────────────────────────────────────────────────────
        $display("");
        $display("=====================================================");
        $display("  FINAL RESULTS");
        $display("  Tests         : %0d", tests);
        $display("  Sym correct   : %0d / %0d", sym_correct, tests);
        if (tests > 0)
            $display("  Sym Accuracy  : %.2f%%",
                     100.0 * real'(sym_correct) / real'(tests));
        $display("  Sym errors    : %0d  (SER = %.6f)",
                 sym_errors, real'(sym_errors) / real'(tests));
        $display("  Bit errors    : %0d / %0d",
                 total_bit_errors, total_bits);
        if (total_bits > 0)
            $display("  BER           : %.6f",
                     real'(total_bit_errors) / real'(total_bits));
        $display("  RTL outputs   : build/rtl_outputs.txt");
        $display("  Run compare_outputs.py to generate plots.");
        $display("=====================================================");
        $finish;
    end

    // Safety timeout
    initial begin
        #5_000_000_000;
        $display("WATCHDOG TIMEOUT — simulation aborted.");
        $finish;
    end

endmodule
