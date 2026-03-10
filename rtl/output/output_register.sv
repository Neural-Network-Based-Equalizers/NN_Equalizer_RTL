// ============================================================================
// Output Register
// ============================================================================
// Stores the final I_out and Q_out computations.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module output_register (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        valid_in,
    input  logic [15:0] i_in,
    input  logic [15:0] q_in,
    output logic [15:0] i_out,
    output logic [15:0] q_out,
    output logic        valid_out
);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            i_out     <= '0;
            q_out     <= '0;
            valid_out <= 1'b0;
        end else begin
            valid_out <= valid_in;
            if (valid_in) begin
                i_out <= i_in;
                q_out <= q_in;
            end
        end
    end

endmodule
