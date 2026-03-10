// ============================================================================
// Layer 3 Wrapper — Output Layer (dense_5): 32 → 2, Linear (NO ReLU)
// ============================================================================
// Instantiates the generic dense_layer with L3 parameters.
// Connects to external L3 weight ROM and L3 bias ROM.
// Inputs: 32 × 16b Q1.14 from L2 pipeline register.
// Outputs: 2 × 16b Q1.14 → I_out and Q_out.
//
// CRITICAL: USE_RELU = 0 — output layer uses linear activation!
// ============================================================================

module layer3_wrapper
    import fixed_point_pkg::*;
(
    // ── Clock & Reset ────────────────────────────────────────────────────
    input  logic                          clk,
    input  logic                          rst_n,

    // ── Control ──────────────────────────────────────────────────────────
    input  logic                          start,
    output logic                          done,

    // ── Input Data (32 × 16b from L2 pipeline register) ─────────────────
    input  logic signed [L3_N_IN-1:0][DATA_WIDTH-1:0]  inputs,

    // ── Weight ROM Interface ─────────────────────────────────────────────
    output logic [L3_W_ADDR_W-1:0]        w_addr,
    input  logic signed [DATA_WIDTH-1:0]  w_data,

    // ── Bias ROM Interface ───────────────────────────────────────────────
    output logic [L3_B_ADDR_W-1:0]        b_addr,
    input  logic signed [DATA_WIDTH-1:0]  b_data,

    // ── Final Outputs (I and Q) ──────────────────────────────────────────
    output logic signed [DATA_WIDTH-1:0]  i_out,     // In-phase
    output logic signed [DATA_WIDTH-1:0]  q_out      // Quadrature
);
    logic signed [L3_N_OUT-1:0][DATA_WIDTH-1:0] l3_internal_outputs;

    // ── Dense Layer Instance ─────────────────────────────────────────────
    dense_layer #(
        .N_IN      (L3_N_IN),
        .N_OUT     (L3_N_OUT),
        .USE_RELU  (L3_USE_RELU),       // 0 = Linear (NO ReLU!)
        .W_ADDR_W  (L3_W_ADDR_W),
        .B_ADDR_W  (L3_B_ADDR_W)
    ) u_dense (
        .clk        (clk),
        .rst_n      (rst_n),
        .start      (start),
        .layer_done (done),
        .inputs     (inputs),
        .w_addr     (w_addr),
        .w_data     (w_data),
        .b_addr     (b_addr),
        .b_data     (b_data),
        .outputs    (l3_internal_outputs)
    );

    // ── Convenience output aliases ───────────────────────────────────────
    assign i_out = l3_internal_outputs[0];
    assign q_out = l3_internal_outputs[1];

endmodule
