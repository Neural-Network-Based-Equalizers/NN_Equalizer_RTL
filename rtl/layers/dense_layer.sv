// ============================================================================
// Dense Layer — Generic Parameterized Time-Multiplexed Layer
// ============================================================================
// A single neuron compute engine is reused for all N_OUT neurons.
// The built-in sequencer (FSM) drives:
//   - input_idx counter:  selects which input to feed the MAC
//   - neuron_idx counter: selects which neuron is being computed
//   - ROM addresses:      w_addr = input_idx * N_OUT + neuron_idx
//   - Control signals:    acc_clear, acc_en, output write-enable
//
// Timing per neuron: N_IN MAC cycles + 1 post/write = N_IN + 1
// Total layer time:  N_OUT × (N_IN + 1) cycles
//
// See architecture docs Sections ② and ⑦ for diagrams and waveforms.
// ============================================================================

module dense_layer
    import fixed_point_pkg::*;
#(
    parameter int N_IN        = 10,     // Number of inputs
    parameter int N_OUT       = 32,     // Number of output neurons
    parameter int USE_RELU    = 1,      // 1 = ReLU activation, 0 = Linear
    parameter int W_ADDR_W    = 9,      // Weight ROM address width
    parameter int B_ADDR_W    = 5       // Bias ROM address width
)(
    // ── Clock & Reset ────────────────────────────────────────────────────
    input  logic                          clk,
    input  logic                          rst_n,

    // ── Control ──────────────────────────────────────────────────────────
    input  logic                          start,      // Pulse to begin layer computation
    output logic                          layer_done,  // Pulse when all neurons complete

    // ── Input Data (held stable during computation) ──────────────────────
    input  logic signed [N_IN-1:0][DATA_WIDTH-1:0]  inputs,

    // ── Weight ROM Interface (external ROM) ──────────────────────────────
    output logic [W_ADDR_W-1:0]           w_addr,     // Weight ROM address
    input  logic signed [DATA_WIDTH-1:0]  w_data,     // Weight ROM data

    // ── Bias ROM Interface (external ROM) ────────────────────────────────
    output logic [B_ADDR_W-1:0]           b_addr,     // Bias ROM address
    input  logic signed [DATA_WIDTH-1:0]  b_data,     // Bias ROM data

    // ── Output Register Bank ─────────────────────────────────────────────
    output logic signed [N_OUT-1:0][DATA_WIDTH-1:0] outputs
);

    // ═══════════════════════════════════════════════════════════════════
    // FSM States
    // ═══════════════════════════════════════════════════════════════════
    typedef enum logic [1:0] {
        S_IDLE       = 2'b00,   // Waiting for start
        S_MAC_LOOP   = 2'b01,   // N_IN cycles: accumulate products
        S_POST_WRITE = 2'b10    // 1 cycle: shift+bias+relu+sat, write result
    } state_t;

    state_t state, next_state;

    // ═══════════════════════════════════════════════════════════════════
    // Counters
    // ═══════════════════════════════════════════════════════════════════
    // Use enough bits to hold the max index value
    localparam int INPUT_IDX_W  = $clog2(N_IN);
    localparam int NEURON_IDX_W = $clog2(N_OUT > 1 ? N_OUT : 2);

    logic [INPUT_IDX_W-1:0]   input_idx;
    logic [NEURON_IDX_W-1:0]  neuron_idx;

    // ═══════════════════════════════════════════════════════════════════
    // Neuron Compute Engine Signals
    // ═══════════════════════════════════════════════════════════════════
    logic signed [DATA_WIDTH-1:0]  nc_a_in;
    logic signed [DATA_WIDTH-1:0]  nc_b_in;
    logic                          nc_acc_clear;
    logic                          nc_acc_en;
    logic signed [DATA_WIDTH-1:0]  nc_bias;
    logic signed [ACC_WIDTH-1:0]   nc_acc_out;
    logic signed [DATA_WIDTH-1:0]  nc_neuron_out;

    // ═══════════════════════════════════════════════════════════════════
    // Neuron Compute Engine Instance
    // ═══════════════════════════════════════════════════════════════════
    neuron_compute u_neuron (
        .clk        (clk),
        .rst_n      (rst_n),
        .a_in       (nc_a_in),
        .b_in       (nc_b_in),
        .acc_clear  (nc_acc_clear),
        .acc_en     (nc_acc_en),
        .bias       (nc_bias),
        .use_relu   (USE_RELU[0]),
        .acc_out    (nc_acc_out),
        .neuron_out (nc_neuron_out)
    );
    
    // DEBUG TRACE
    always_ff @(posedge clk) begin
        if (state == S_MAC_LOOP && N_IN == 10) begin
            $display("L1 MAC: in_idx=%0d w_addr=%0d a_in=%h b_in=%hx bias=%h acc=%hx", input_idx, w_addr, nc_a_in, nc_b_in, nc_bias, nc_acc_out);
        end
    end

    // ═══════════════════════════════════════════════════════════════════
    // FSM — State Register
    // ═══════════════════════════════════════════════════════════════════
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= next_state;
    end

    // ═══════════════════════════════════════════════════════════════════
    // FSM — Next State Logic
    // ═══════════════════════════════════════════════════════════════════
    always_comb begin
        next_state = state;
        case (state)
            S_IDLE: begin
                if (start)
                    next_state = S_MAC_LOOP;
            end

            S_MAC_LOOP: begin
                // After N_IN MAC cycles, go to post-processing + write
                if (input_idx == INPUT_IDX_W'(N_IN - 1))
                    next_state = S_POST_WRITE;
            end

            S_POST_WRITE: begin
                // After writing, either next neuron or done
                if (neuron_idx == NEURON_IDX_W'(N_OUT - 1))
                    next_state = S_IDLE;        // All neurons done
                else
                    next_state = S_MAC_LOOP;    // Next neuron
            end

            default: next_state = S_IDLE;
        endcase
    end

    // ═══════════════════════════════════════════════════════════════════
    // Counter Logic
    // ═══════════════════════════════════════════════════════════════════
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            input_idx  <= '0;
            neuron_idx <= '0;
        end else begin
            case (state)
                S_IDLE: begin
                    input_idx  <= '0;
                    neuron_idx <= '0;
                end

                S_MAC_LOOP: begin
                    if (input_idx == INPUT_IDX_W'(N_IN - 1))
                        input_idx <= '0;
                    else
                        input_idx <= input_idx + 1'b1;
                end

                S_POST_WRITE: begin
                    input_idx  <= '0;
                    neuron_idx <= neuron_idx + 1'b1;
                end

                default: begin
                    input_idx  <= '0;
                    neuron_idx <= '0;
                end
            endcase
        end
    end

    // ═══════════════════════════════════════════════════════════════════
    // Datapath MUX & ROM Address Logic
    // ═══════════════════════════════════════════════════════════════════
    always_comb begin
        // Defaults
        nc_a_in      = '0;
        nc_b_in      = '0;
        nc_acc_clear = 1'b0;
        nc_acc_en    = 1'b0;
        nc_bias      = '0;
        w_addr       = '0;
        b_addr       = '0;

        case (state)
            S_MAC_LOOP: begin
                // Input MUX: select input[input_idx]
                nc_a_in = inputs[input_idx];

                // Weight ROM address: input_idx * N_OUT + neuron_idx
                w_addr = W_ADDR_W'(input_idx * N_OUT + neuron_idx);

                // Weight data from ROM (combinational read)
                nc_b_in = w_data;

                // Clear accumulator feedback on first input of each neuron
                nc_acc_clear = (input_idx == '0);

                // Enable accumulation
                nc_acc_en = 1'b1;
            end

            S_POST_WRITE: begin
                // Bias ROM address: neuron_idx
                b_addr = B_ADDR_W'(neuron_idx);

                // Bias data from ROM (combinational read)
                nc_bias = b_data;

                // acc_en = 0 (default), so accumulator is frozen
                // neuron_out = saturate(relu(acc>>>14 + bias)) — all combinational
            end

            default: begin
                // IDLE: all defaults (zeros)
            end
        endcase
    end

    // ═══════════════════════════════════════════════════════════════════
    // Output Register Bank — Write Logic
    // ═══════════════════════════════════════════════════════════════════
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            outputs <= '0;
        end else if (state == S_POST_WRITE) begin
            outputs[neuron_idx] <= nc_neuron_out;
        end
    end

    // ═══════════════════════════════════════════════════════════════════
    // Layer Done Pulse
    // ═══════════════════════════════════════════════════════════════════
    assign layer_done = (state == S_POST_WRITE) &&
                        (neuron_idx == NEURON_IDX_W'(N_OUT - 1));

endmodule
