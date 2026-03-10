// ============================================================================
// Equalizer Control FSM
// ============================================================================
// Master state machine that controls the high-level data flow through the 
// neural network equalizer pipelined stages.
// ============================================================================

`include "defines.vh"

module equalizer_fsm (
    input  logic clk,
    input  logic rst_n,
    
    // External interface
    input  logic symbol_valid,
    output logic valid_out,
    
    // Internal controls
    output logic window_shift_en,
    output logic layer1_start,
    output logic layer2_start,
    output logic layer3_start,
    
    // Status from layers
    input  logic layer1_done,
    input  logic layer2_done,
    input  logic layer3_done
);

    typedef enum logic [3:0] {
        IDLE,
        SHIFT_WINDOW,
        SCALE_INPUT,
        COMPUTE_L1,
        WAIT_L1,
        COMPUTE_L2,
        WAIT_L2,
        COMPUTE_L3,
        OUTPUT_VALID
    } state_t;

    state_t current_state, next_state;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) current_state <= IDLE;
        else        current_state <= next_state;
    end

    always_comb begin
        // Default outputs
        window_shift_en = 1'b0;
        layer1_start    = 1'b0;
        layer2_start    = 1'b0;
        layer3_start    = 1'b0;
        valid_out       = 1'b0;
        next_state      = current_state;
        
        case (current_state)
            IDLE: begin
                if (symbol_valid) begin
                    next_state = SHIFT_WINDOW;
                end
            end
            
            SHIFT_WINDOW: begin
                window_shift_en = 1'b1;
                next_state      = SCALE_INPUT;
            end
            
            SCALE_INPUT: begin
                layer1_start = 1'b1;        // Pulse start for 1 cycle
                next_state   = COMPUTE_L1;
            end
            
            COMPUTE_L1: begin
                if (layer1_done) next_state = WAIT_L1;
            end
            
            WAIT_L1: begin
                layer2_start = 1'b1;        // Pulse start for 1 cycle
                next_state   = COMPUTE_L2;
            end
            
            COMPUTE_L2: begin
                if (layer2_done) next_state = WAIT_L2;
            end
            
            WAIT_L2: begin
                layer3_start = 1'b1;        // Pulse start for 1 cycle
                next_state   = COMPUTE_L3;
            end
            
            COMPUTE_L3: begin
                if (layer3_done) next_state = OUTPUT_VALID;
            end
            
            OUTPUT_VALID: begin
                valid_out  = 1'b1;
                next_state = IDLE;
            end
            
            default: next_state = IDLE;
        endcase
    end

endmodule
