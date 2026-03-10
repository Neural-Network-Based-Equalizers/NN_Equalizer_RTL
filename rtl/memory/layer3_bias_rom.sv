// ============================================================================
// Layer 3 Bias ROM
// ============================================================================
// Distributed RAM storing biases for Layer 3. Depth = 2.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module layer3_bias_rom (
    input  logic [0:0]  addr,
    output logic [15:0] data_out
);

    logic [15:0] rom [0:1];

    initial begin
        $readmemh("d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/data/weights/L3_b_hex.txt", rom);
    end

    // Combinational read for Distributed RAM
    assign data_out = rom[addr];

endmodule
