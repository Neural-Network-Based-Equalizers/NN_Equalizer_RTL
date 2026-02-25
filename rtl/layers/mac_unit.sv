`timescale 1ns / 1ps

module mac_unit (
    input  logic                      clk,
    input  logic                      rst_n,

    // Control signals
    input  logic                      clr_acc,     // Clear accumulator
    input  logic                      en_mac,      // Enable MAC operation (acc <= acc + a*b)
    input  logic                      load_bias,   // Load bias and perform post-processing
    input  logic                      relu_en,     // Enable ReLU activation

    // Data inputs
    input  logic signed [15:0]        a,
    input  logic signed [15:0]        b,
    input  logic signed [15:0]        bias,

    // Output
    output logic signed [15:0]        out,
    output logic                      out_valid
);

    import fixed_point_pkg::*;

    logic signed [63:0] accumulator;
    logic signed [31:0] product;

    // Intermediate signals for post-processing
    logic signed [63:0] acc_shifted;
    logic signed [63:0] acc_biased;
    logic signed [63:0] acc_relu;

    // Multiplier
    always_comb product = a * b;

    // Post-processing logic (combinational based on current accumulator)
    always_comb begin
        acc_shifted = accumulator >>> FRAC_BITS;
        acc_biased  = acc_shifted + bias;

        if (relu_en && acc_biased < 0)
            acc_relu = '0;
        else
            acc_relu = acc_biased;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            accumulator <= '0;
            out         <= '0;
            out_valid   <= 0;
        end else begin
            out_valid <= 0; // Default

            // Accumulator control
            if (clr_acc) begin
                accumulator <= '0;
            end else if (en_mac) begin
                accumulator <= accumulator + product;
            end

            // Output latching
            if (load_bias) begin
                out       <= saturate(acc_relu);
                out_valid <= 1;
            end
        end
    end

endmodule
