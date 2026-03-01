// ============================================================================
// Neuron Compute — Full Single-Neuron Datapath
// ============================================================================
// Wraps the MAC unit with post-processing (all combinational):
//   1. Arithmetic right shift: acc >>> 14  (Q2.28 → Q2.14 in 64b)
//   2. Bias addition: shifted + sign_extend(bias)
//   3. Activation: ReLU or Linear bypass
//   4. Saturation: 64b → 16b clamp to [-32768, +32767]
//
// The MAC unit handles the sequential accumulation (N_IN cycles).
// Post-processing is applied combinationally on the final acc_out
// by the parent module (dense_layer) after the MAC loop completes.
//
// See architecture docs Section ① for the full datapath diagram.
// ============================================================================

module neuron_compute
    import fixed_point_pkg::*;
(
    // ── Clock & Reset ────────────────────────────────────────────────────
    input  logic                           clk,
    input  logic                           rst_n,

    // ── MAC Inputs ───────────────────────────────────────────────────────
    input  logic signed [DATA_WIDTH-1:0]   a_in,       // Selected input value
    input  logic signed [DATA_WIDTH-1:0]   b_in,       // Weight from ROM
    input  logic                           acc_clear,   // Clear accumulator (new neuron)
    input  logic                           acc_en,      // Enable accumulator update

    // ── Post-Processing Inputs ───────────────────────────────────────────
    input  logic signed [DATA_WIDTH-1:0]   bias,       // Bias from ROM (16b Q1.14)
    input  logic                           use_relu,   // 1 = ReLU, 0 = Linear

    // ── Outputs ──────────────────────────────────────────────────────────
    output logic signed [ACC_WIDTH-1:0]    acc_out,     // Raw accumulator (debug)
    output logic signed [DATA_WIDTH-1:0]   neuron_out   // Final 16b saturated output
);

    // ── Internal Signals ─────────────────────────────────────────────────
    logic signed [ACC_WIDTH-1:0]  shifted;       // After >>> 14
    logic signed [ACC_WIDTH-1:0]  bias_ext;      // Sign-extended bias (16b → 64b)
    logic signed [ACC_WIDTH-1:0]  biased;        // After bias addition
    logic signed [ACC_WIDTH-1:0]  activated;     // After ReLU / Linear

    // ── MAC Unit Instance ────────────────────────────────────────────────
    mac_unit u_mac (
        .clk       (clk),
        .rst_n     (rst_n),
        .a_in      (a_in),
        .b_in      (b_in),
        .acc_clear (acc_clear),
        .acc_en    (acc_en),
        .acc_out   (acc_out)
    );

    // ── Post-Processing (Combinational) ──────────────────────────────────
    // These signals are valid only after MAC loop completes (mac_done).
    // The dense_layer FSM ensures they are sampled at the right time.

    // Step 1: Arithmetic right shift by FRAC_BITS (Q2.28 → Q2.14 in 64b)
    assign shifted = acc_out >>> FRAC_BITS;

    // Step 2: Sign-extend bias from 16b to 64b, then add
    assign bias_ext = {{(ACC_WIDTH - DATA_WIDTH){bias[DATA_WIDTH-1]}}, bias};
    assign biased   = shifted + bias_ext;

    // Step 3: Activation (ReLU / Linear)
    relu_activation u_relu (
        .data_in  (biased),
        .use_relu (use_relu),
        .data_out (activated)
    );

    // Step 4: Saturate 64b → 16b
    saturate_unit u_sat (
        .data_in  (activated),
        .data_out (neuron_out)
    );

endmodule
