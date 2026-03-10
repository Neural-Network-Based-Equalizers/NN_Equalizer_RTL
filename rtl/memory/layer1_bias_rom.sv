// ============================================================================
// Layer 1 Bias ROM
// ============================================================================
// Distributed RAM storing biases for Layer 1. Depth = 32.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module layer1_bias_rom (
    input  logic [4:0]  addr,
    output logic [15:0] data_out
);

    logic [15:0] rom [0:31];

    initial begin
        $readmemh("d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/data/weights/L1_b_hex.txt", rom);
    end

    // Combinational read for Distributed RAM
    assign data_out = rom[addr];

endmodule
