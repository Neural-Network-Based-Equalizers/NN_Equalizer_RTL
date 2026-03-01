// ============================================================================
// Fixed-Point Package — Shared Constants & Types for NN Equalizer
// ============================================================================
// Q-Format: Q1.14 (1 sign bit, 1 integer bit, 14 fractional bits)
// All weights, biases, inputs, and inter-layer values are 16-bit Q1.14.
// Accumulator is 64-bit to match C++ golden reference (long long).
// ============================================================================

package fixed_point_pkg;

    // ── Data Width Constants ──────────────────────────────────────────────
    localparam int DATA_WIDTH   = 16;       // Q1.14 operand width
    localparam int ACC_WIDTH    = 64;       // Accumulator width (C++ long long match)
    localparam int PROD_WIDTH   = 32;       // 16b × 16b product width
    localparam int FRAC_BITS    = 14;       // Fractional bits in Q1.14

    // ── Saturation Limits ────────────────────────────────────────────────
    localparam int MAX_VAL      =  32767;   // +1.999... in Q1.14
    localparam int MIN_VAL      = -32768;   // -2.0 in Q1.14

    // ── Layer 1 Parameters (dense_3: 10 → 32, ReLU) ─────────────────────
    localparam int L1_N_IN      = 10;
    localparam int L1_N_OUT     = 32;
    localparam int L1_USE_RELU  = 1;
    localparam int L1_W_DEPTH   = L1_N_IN * L1_N_OUT;  // 320
    localparam int L1_W_ADDR_W  = 9;                    // ceil(log2(320))
    localparam int L1_B_ADDR_W  = 5;                    // ceil(log2(32))

    // ── Layer 2 Parameters (dense_4: 32 → 32, ReLU) ─────────────────────
    localparam int L2_N_IN      = 32;
    localparam int L2_N_OUT     = 32;
    localparam int L2_USE_RELU  = 1;
    localparam int L2_W_DEPTH   = L2_N_IN * L2_N_OUT;  // 1024
    localparam int L2_W_ADDR_W  = 10;                   // ceil(log2(1024))
    localparam int L2_B_ADDR_W  = 5;                    // ceil(log2(32))

    // ── Layer 3 Parameters (dense_5: 32 → 2, Linear) ────────────────────
    localparam int L3_N_IN      = 32;
    localparam int L3_N_OUT     = 2;
    localparam int L3_USE_RELU  = 0;
    localparam int L3_W_DEPTH   = L3_N_IN * L3_N_OUT;  // 64
    localparam int L3_W_ADDR_W  = 6;                    // ceil(log2(64))
    localparam int L3_B_ADDR_W  = 1;                    // ceil(log2(2))

endpackage
