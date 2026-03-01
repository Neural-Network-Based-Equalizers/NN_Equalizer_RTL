// ============================================================================
// Layer 1 Wrapper — Hidden Layer (dense_3): 10 → 32, ReLU
// ============================================================================
// Instantiates the generic dense_layer with L1 parameters.
// Connects to external L1 weight ROM and L1 bias ROM.
// Inputs: 10 × 16b Q1.14 scaled values (from input scaler).
// Outputs: 32 × 16b Q1.14 activated values + layer_done pulse.
// ============================================================================

module layer1_wrapper
    import fixed_point_pkg::*;
(
    // ── Clock & Reset ────────────────────────────────────────────────────
    input  logic                          clk,
    input  logic                          rst_n,

    // ── Control ──────────────────────────────────────────────────────────
    input  logic                          start,
    output logic                          layer_done,

    // ── Input Data (10 × 16b from input scaler) ─────────────────────────
    input  logic signed [DATA_WIDTH-1:0]  inputs [0:L1_N_IN-1],

    // ── Weight ROM Interface ─────────────────────────────────────────────
    output logic [L1_W_ADDR_W-1:0]        w_addr,
    input  logic signed [DATA_WIDTH-1:0]  w_data,

    // ── Bias ROM Interface ───────────────────────────────────────────────
    output logic [L1_B_ADDR_W-1:0]        b_addr,
    input  logic signed [DATA_WIDTH-1:0]  b_data,

    // ── Output Register Bank (32 × 16b) ──────────────────────────────────
    output logic signed [DATA_WIDTH-1:0]  outputs [0:L1_N_OUT-1]
);

    // ── Dense Layer Instance ─────────────────────────────────────────────
    dense_layer #(
        .N_IN      (L1_N_IN),
        .N_OUT     (L1_N_OUT),
        .USE_RELU  (L1_USE_RELU),
        .W_ADDR_W  (L1_W_ADDR_W),
        .B_ADDR_W  (L1_B_ADDR_W)
    ) u_dense (
        .clk        (clk),
        .rst_n      (rst_n),
        .start      (start),
        .layer_done (layer_done),
        .inputs     (inputs),
        .w_addr     (w_addr),
        .w_data     (w_data),
        .b_addr     (b_addr),
        .b_data     (b_data),
        .outputs    (outputs)
    );

endmodule
