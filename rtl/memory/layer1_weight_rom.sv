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

    always_ff @(posedge clk) begin
        data_out <= rom[addr];
// DEBUG LOG
//        if (addr == 0 || addr == 1) $display("L1_W_ROM: addr=%0d, reading %h", addr, rom[addr]);
    end

endmodule
