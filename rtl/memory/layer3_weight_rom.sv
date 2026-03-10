// ============================================================================
// Layer 3 Weight ROM
// ============================================================================
// Distributed RAM storing weights for Layer 3. Depth = 32 * 2 = 64.
// ============================================================================

`include "defines.vh"
import fixed_point_pkg::*;

module layer3_weight_rom (
    input  logic [5:0]  addr,
    output logic [15:0] data_out
);

    logic [15:0] rom [0:63];

    initial begin
        $readmemh("d:/Graduation Project/NN Equlizeer RTL/NN_Equalizer_RTL/data/weights/L3_W_hex.txt", rom);
    end

    // Combinational read for Distributed RAM
    assign data_out = rom[addr];

endmodule
