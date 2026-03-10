// ============================================================================
// Layer 2 Weight ROM
// ============================================================================
// Block RAM storing weights for Layer 2. Depth = 32 * 32 = 1024.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module layer2_weight_rom (
    input  logic        clk,
    input  logic [9:0]  addr,
    output logic [15:0] data_out
);

    logic [15:0] rom [0:1023];

    initial begin
        $readmemh("d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/data/weights/L2_W_hex.txt", rom);
    end

    always_ff @(posedge clk) begin
        data_out <= rom[addr];
    end

endmodule
