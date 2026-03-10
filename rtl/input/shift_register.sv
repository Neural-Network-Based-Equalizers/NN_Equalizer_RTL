// ============================================================================
// Shift Register / Window Buffer
// ============================================================================
// Stores the last 5 received complex symbols (10 Q1.14 values total).
// Shifts in a new [Re, Im] pair when shift_en is asserted.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module shift_register (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        shift_en,
    input  logic [15:0] s_in_re,    // New symbol Real part
    input  logic [15:0] s_in_im,    // New symbol Imaginary part
    output logic [9:0][15:0] window // 10 elements: [Re-2, Im-2, ..., Re+2, Im+2]
);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            window <= '0;
        end else if (shift_en) begin
            // Shift older symbols to the left (lower indices)
            // [0,1] = oldest, [8,9] = newest
            window[0] <= window[2];
            window[1] <= window[3];
            window[2] <= window[4];
            window[3] <= window[5];
            window[4] <= window[6];
            window[5] <= window[7];
            window[6] <= window[8];
            window[7] <= window[9];
            
            // Newest symbol at the end
            window[8] <= s_in_re;
            window[9] <= s_in_im;
        end
    end

endmodule
