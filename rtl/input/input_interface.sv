// ============================================================================
// Input Interface Wrapper
// ============================================================================
// Combines the Shift Register and Input Scaler blocks.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module input_interface (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        shift_en,
    input  logic [15:0] s_in_re,    
    input  logic [15:0] s_in_im,    
    output logic [9:0][15:0] scaled_window
);

    logic [9:0][15:0] window_unscaled;

    // Instantiate Shift Register
    shift_register u_shift_reg (
        .clk      (clk),
        .rst_n    (rst_n),
        .shift_en (shift_en),
        .s_in_re  (s_in_re),
        .s_in_im  (s_in_im),
        .window   (window_unscaled)
    );

    // Instantiate Pre-Scaler
    input_scaler u_scaler (
        .unscaled_in (window_unscaled),
        .scaled_out  (scaled_window)
    );
    
    // DEBUG LOG
    always_ff @(posedge clk) begin
        if (shift_en) begin
            $display("Input_IF: shift_en=1 s_in_re=%h", s_in_re);
            $display("Input_IF internal: window_unscaled[0]=%h scaled_window[0]=%hx", window_unscaled[0], scaled_window[0]);
        end
    end

endmodule
