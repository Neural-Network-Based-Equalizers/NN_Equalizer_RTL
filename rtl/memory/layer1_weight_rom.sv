// ============================================================================
// Layer 1 Weight ROM
// ============================================================================
// Block RAM storing weights for Layer 1. Depth = 10 * 32 = 320.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module layer1_weight_rom (
    input  logic        clk,
    input  logic [8:0]  addr,
    output logic [15:0] data_out
);

    logic [15:0] rom [0:319];

    initial begin
        $readmemh("d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/data/weights/L1_W_hex.txt", rom);
    end

    // Combinational read
    assign data_out = rom[addr];

endmodule
