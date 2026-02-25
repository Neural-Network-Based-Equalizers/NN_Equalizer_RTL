package fixed_point_pkg;
    // Q1.14 Format
    localparam int WIDTH = 16;
    localparam int FRAC_BITS = 14;

    // Saturation limits for 16-bit signed integer
    localparam signed [WIDTH-1:0] MAX_VAL = 16'sh7FFF; // 32767
    localparam signed [WIDTH-1:0] MIN_VAL = 16'sh8000; // -32768

    // Type definition for Q1.14 fixed-point number
    typedef logic signed [WIDTH-1:0] q1_14_t;

    // Function to saturate a 64-bit value to 16-bit range
    function automatic q1_14_t saturate(input logic signed [63:0] val);
        if (val > MAX_VAL)
            return MAX_VAL;
        else if (val < MIN_VAL)
            return MIN_VAL;
        else
            return q1_14_t'(val);
    endfunction

endpackage
