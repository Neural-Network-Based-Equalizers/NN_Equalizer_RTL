// ============================================================================
// MAC Unit — Multiply-Accumulate Engine
// ============================================================================
// Core arithmetic datapath for the neuron compute engine.
// Performs one multiply-accumulate per clock cycle.
//
// CRITICAL DESIGN NOTE: The acc_clear MUX is on the FEEDBACK path to the
// adder (not on the adder output). This means:
//   - When acc_clear=1: feedback = 0, so sum = ext_prod + 0 = first product
//   - When acc_clear=0: feedback = acc_reg, so sum = ext_prod + acc_reg
//
// This way NO MAC cycle is wasted — the first product is captured in cycle 0.
// Matches C++ golden reference: accumulator=0; for(i) acc += input[i]*weight[i]
// ============================================================================

module mac_unit
    import fixed_point_pkg::*;
(
    input  logic                           clk,
    input  logic                           rst_n,
    input  logic signed [DATA_WIDTH-1:0]   a_in,       // Input value (from MUX)
    input  logic signed [DATA_WIDTH-1:0]   b_in,       // Weight value (from ROM)
    input  logic                           acc_clear,   // 1 = zero feedback, 0 = use acc_reg
    input  logic                           acc_en,      // Enable accumulator update
    output logic signed [ACC_WIDTH-1:0]    acc_out      // Current accumulator value
);

    // ── Internal Signals ─────────────────────────────────────────────────
    logic signed [PROD_WIDTH-1:0]  product;     // 16b × 16b = 32b Q2.28
    logic signed [ACC_WIDTH-1:0]   ext_prod;    // Sign-extended product (64b)
    logic signed [ACC_WIDTH-1:0]   feedback;    // MUX: 0 or acc_reg
    logic signed [ACC_WIDTH-1:0]   sum;         // MAC adder output
    logic signed [ACC_WIDTH-1:0]   acc_reg;     // Accumulator register

    // ── Combinational Datapath ───────────────────────────────────────────

    // Stage 1: Signed multiply (16b × 16b → 32b)
    // Must explicitly widen operands to 32b before multiply to prevent
    // 16-bit overflow (e.g., 16384 × 8192 = 134217728 needs 28 bits)
    logic signed [PROD_WIDTH-1:0] a_wide, b_wide;
    assign a_wide  = {{(PROD_WIDTH - DATA_WIDTH){a_in[DATA_WIDTH-1]}}, a_in};
    assign b_wide  = {{(PROD_WIDTH - DATA_WIDTH){b_in[DATA_WIDTH-1]}}, b_in};
    assign product = a_wide * b_wide;

    // Stage 2: Sign-extend 32b → 64b
    assign ext_prod = {{(ACC_WIDTH - PROD_WIDTH){product[PROD_WIDTH-1]}}, product};

    // Stage 3: Feedback MUX — clear selects zero as "previous accumulator"
    //          This is the key: on first cycle of a neuron, feedback=0,
    //          so sum = product + 0 = first product (not wasted!)
    assign feedback = acc_clear ? {ACC_WIDTH{1'b0}} : acc_reg;

    // Stage 4: MAC adder (64-bit add)
    assign sum = ext_prod + feedback;

    // ── Accumulator Register ─────────────────────────────────────────────
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            acc_reg <= '0;
        else if (acc_en)
            acc_reg <= sum;
    end

    // ── Output ───────────────────────────────────────────────────────────
    assign acc_out = acc_reg;

endmodule
