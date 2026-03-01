// ============================================================================
// Pipeline Register — Parameterized Inter-Layer Buffer
// ============================================================================
// Captures a snapshot of data on load_en pulse. Used between layers to
// prevent data tearing (see architecture_rationale.md Section ⑩).
//
// When L1 finishes all N_OUT neurons, layer_done pulses → load_en captures
// all 32×16b outputs in a single clock edge → L2 reads from this stable copy.
// ============================================================================

module pipeline_reg #(
    parameter int WIDTH = 512    // Total data width (e.g., 32 × 16 = 512 bits)
)(
    input  logic              clk,
    input  logic              rst_n,
    input  logic              load_en,   // Capture pulse (typically = layer_done)
    input  logic [WIDTH-1:0]  data_in,
    output logic [WIDTH-1:0]  data_out
);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            data_out <= '0;
        else if (load_en)
            data_out <= data_in;
    end

endmodule
