// ============================================================================
// Input Scaler
// ============================================================================
// Fixed Pre-Scaler (÷5.0) mapping the signal to [-1.0, +1.0] Q1.14 range.
// Multiplies by constant 3277 (floor(16384/5)) and shifts right by 14.
// Takes 10 inputs and produces 10 scaled outputs.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module input_scaler (
    input  logic [9:0][15:0] unscaled_in,
    output logic [9:0][15:0] scaled_out
);

    parameter signed [15:0] SCALE_FACTOR = 16'sd3277; // ~0.2 in Q1.14 is approximately 0.2000122 (1/5)

    genvar i;
    generate
        for (i = 0; i < 10; i++) begin : gen_scaler
            // Use 32-bit signed multiply to avoid overflow before shifting
            logic signed [31:0] mul_result;
            
            assign mul_result = $signed(unscaled_in[i]) * SCALE_FACTOR;
            // Arithmetic right shift by 14 to return to Q1.14
            assign scaled_out[i] = mul_result[29:14]; // Taking 16 bits after shift
        end
    endgenerate

endmodule
