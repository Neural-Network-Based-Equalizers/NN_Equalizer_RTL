// ============================================================================
// ReLU Activation — Conditional ReLU / Linear Bypass
// ============================================================================
// Pure combinational. Implements the activation function for all layers:
//   - Hidden layers (L1, L2):  use_relu=1 → if (data_in < 0) out = 0
//   - Output layer  (L3):     use_relu=0 → out = data_in (linear bypass)
//
// Hardware trick: check MSB (sign bit [63]) instead of a full comparator.
// See architecture_rationale.md Section ⑨.
// ============================================================================

module relu_activation
    import fixed_point_pkg::*;
(
    input  logic signed [ACC_WIDTH-1:0] data_in,    // 64-bit signed input
    input  logic                        use_relu,   // 1 = ReLU (hidden), 0 = Linear (output)
    output logic signed [ACC_WIDTH-1:0] data_out    // 64-bit activated output
);

    always_comb begin
        if (use_relu && data_in[ACC_WIDTH-1])       // Sign bit == 1 means negative
            data_out = '0;                           // ReLU: clamp to zero
        else
            data_out = data_in;                      // Linear: pass through
    end

endmodule
