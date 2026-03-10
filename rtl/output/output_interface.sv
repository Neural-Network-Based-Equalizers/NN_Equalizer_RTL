// ============================================================================
// Output Interface Wrapper
// ============================================================================
// Handles latching of Layer 3 outputs and ensuring output valid signaling.
// No descaling is performed here, per system specifications, the data remains 
// in Q1.14 domain. 
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module output_interface (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        valid_in,
    input  logic [15:0] i_in,
    input  logic [15:0] q_in,
    output logic [15:0] i_out,
    output logic [15:0] q_out,
    output logic        valid_out
);

    // Instantiate Output Register
    output_register u_out_reg (
        .clk       (clk),
        .rst_n     (rst_n),
        .valid_in  (valid_in),
        .i_in      (i_in),
        .q_in      (q_in),
        .i_out     (i_out),
        .q_out     (q_out),
        .valid_out (valid_out)
    );

endmodule
