// ============================================================================
// Saturate Unit — Clamp 64-bit signed → 16-bit signed
// ============================================================================
// Pure combinational. Clips to [-32768, +32767] (Q1.14 range).
// Matches C++ golden reference:
//   if (accumulator > MAX_INT) accumulator = MAX_INT;
//   if (accumulator < MIN_INT) accumulator = MIN_INT;
// ============================================================================

module saturate_unit
    import fixed_point_pkg::*;
(
    input  logic signed [ACC_WIDTH-1:0]  data_in,   // 64-bit signed input
    output logic signed [DATA_WIDTH-1:0] data_out    // 16-bit saturated output
);

    // Use standard Verilog comparisons
    assign data_out = (data_in > 64'sd32767) ? 16'sd32767 :
                      (data_in < -64'sd32768) ? -16'sd32768 :
                      data_in[DATA_WIDTH-1:0];

endmodule
