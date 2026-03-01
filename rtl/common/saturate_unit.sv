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

    always_comb begin
        if (data_in > signed'(64'(MAX_VAL)))
            data_out = DATA_WIDTH'(MAX_VAL);        // Positive saturation: +32767
        else if (data_in < signed'(64'(MIN_VAL)))
            data_out = DATA_WIDTH'(MIN_VAL);        // Negative saturation: -32768
        else
            data_out = data_in[DATA_WIDTH-1:0];     // In range: truncate to 16b
    end

endmodule
