/* ============================================================
 * BIT-EXACT BiLSTM-CNN EQUALIZER HARDWARE SIMULATOR
 * Architecture: CNN Feature Extractor -> BiLSTM -> Dense Output
 *
 * Fixed-Point Format: Q1.14 (16-bit signed)
 *   - All weights, activations, and biases are integers
 *   - After each multiply-accumulate: right-shift by FRAC_BITS
 *
 * Signal Path:  input_window
 *                   |
 *              [CNN Layer]         (1D Conv + ReLU)
 *                   |
 *              [BiLSTM Layer]      (Forward LSTM || Backward LSTM -> concat)
 *                   |
 *              [Dense Output]      (Linear, no activation)
 *                   |
 *              output (I, Q)
 *
 * Weight File Layout (matches Python export script):
 *   CNN_W.txt     : [N_FILTERS, KERNEL_SIZE, N_CHANNELS] row-major
 *   CNN_b.txt     : [N_FILTERS]
 *   LSTM_F_Wi.txt : Input gate  weights (forward),  [LSTM_UNITS, INPUT_SIZE]
 *   LSTM_F_Wf.txt : Forget gate weights (forward),  [LSTM_UNITS, INPUT_SIZE]
 *   LSTM_F_Wg.txt : Cell gate   weights (forward),  [LSTM_UNITS, INPUT_SIZE]
 *   LSTM_F_Wo.txt : Output gate weights (forward),  [LSTM_UNITS, INPUT_SIZE]
 *   LSTM_F_Ui.txt : Recurrent input gate  (forward),[LSTM_UNITS, LSTM_UNITS]
 *   LSTM_F_Uf.txt : Recurrent forget gate (forward),[LSTM_UNITS, LSTM_UNITS]
 *   LSTM_F_Ug.txt : Recurrent cell gate   (forward),[LSTM_UNITS, LSTM_UNITS]
 *   LSTM_F_Uo.txt : Recurrent output gate (forward),[LSTM_UNITS, LSTM_UNITS]
 *   LSTM_F_bi.txt : [LSTM_UNITS] (forward biases)
 *   LSTM_F_bf.txt
 *   LSTM_F_bg.txt
 *   LSTM_F_bo.txt
 *   (Same set prefixed LSTM_B_ for backward LSTM)
 *   DENSE_W.txt   : [OUTPUT_SIZE, 2*LSTM_UNITS] row-major
 *   DENSE_b.txt   : [OUTPUT_SIZE]
 * ============================================================ */

#include <iostream>
#include <vector>
#include <fstream>
#include <algorithm>
#include <string>
#include <cmath>

// ---------------------------------------------------------------
// HARDWARE CONFIGURATION
// ---------------------------------------------------------------
const int FRAC_BITS  = 14;       // Q1.14
const int ONE        = (1 << FRAC_BITS); // 1.0 in fixed point = 16384
const int MAX_INT16  =  32767;
const int MIN_INT16  = -32768;

// Network dimensions (must match Python training config)
const int INPUT_SYMBOLS   = 5;            // Complex symbols in window
const int INPUT_WIDTH     = INPUT_SYMBOLS * 2; // 10 real values (I+Q per symbol)
const int CNN_FILTERS     = 8;            // Number of CNN feature maps
const int CNN_KERNEL      = 3;            // Kernel size (in complex symbols)
const int CNN_KERNEL_W    = CNN_KERNEL * 2; // Kernel width in real samples
const int CNN_OUT_LEN     = INPUT_WIDTH - CNN_KERNEL_W + 1; // Output time steps
const int LSTM_UNITS      = 16;           // Hidden units per direction
const int BILSTM_SIZE     = 2 * LSTM_UNITS; // Concatenated BiLSTM output
const int OUTPUT_SIZE     = 2;            // I + Q output

// ---------------------------------------------------------------
// 1. DATA LOADER
// ---------------------------------------------------------------
std::vector<int> read_file(const std::string& filename) {
    std::vector<int> data;
    std::ifstream file("sim_data/" + filename);
    if (!file.is_open()) {
        std::cerr << "[ERR] Cannot open sim_data/" << filename << std::endl;
        exit(1);
    }
    int val;
    while (file >> val) data.push_back(val);
    std::cout << "[ROM] Loaded " << filename << " -> " << data.size() << " integers" << std::endl;
    return data;
}

// ---------------------------------------------------------------
// 2. FIXED-POINT MATH PRIMITIVES
// ---------------------------------------------------------------

// Saturating 16-bit clamp
inline int sat16(long long x) {
    if (x > MAX_INT16) return MAX_INT16;
    if (x < MIN_INT16) return MIN_INT16;
    return (int)x;
}

// Q1.14 multiply: (a * b) >> 14, saturated
inline int fxp_mul(int a, int b) {
    long long p = (long long)a * (long long)b;
    return sat16(p >> FRAC_BITS);
}

// Q1.14 add, saturated
inline int fxp_add(int a, int b) {
    return sat16((long long)a + (long long)b);
}

// ReLU
inline int relu(int x) {
    return (x > 0) ? x : 0;
}

// ---------------------------------------------------------------
// SIGMOID approximation in fixed-point (piecewise linear)
// Maps Q1.14 integer -> Q1.14 integer in [0, 1)
// Breakpoints: x <= -3: ~0, x >= 3: ~1, linear between
// ---------------------------------------------------------------
int fxp_sigmoid(int x) {
    // Thresholds in Q1.14
    const int NEG_SAT = -3 * ONE;  // -49152
    const int POS_SAT =  3 * ONE;  //  49152

    if (x <= NEG_SAT) return 0;
    if (x >= POS_SAT) return ONE;  // 1.0 in Q1.14

    // Linear interpolation: y = 0.5 + x/(6)
    // In fixed point: y = ONE/2 + x * (ONE/6) >> FRAC_BITS
    // ONE/6 = 16384/6 = 2730 (approx)
    const int SLOPE = 2730; // ~1/6 in Q1.14
    long long y = (long long)(ONE / 2) + (((long long)x * SLOPE) >> FRAC_BITS);
    return sat16(y);
}

// ---------------------------------------------------------------
// TANH approximation in fixed-point (piecewise linear)
// Maps Q1.14 integer -> Q1.14 integer in (-1, 1)
// ---------------------------------------------------------------
int fxp_tanh(int x) {
    const int NEG_SAT = -2 * ONE;  // -32768
    const int POS_SAT =  2 * ONE;  //  32768

    if (x <= NEG_SAT) return -ONE + 1;
    if (x >= POS_SAT) return  ONE - 1;

    // Linear: y = x/2
    long long y = (long long)x >> 1;
    return sat16(y);
}

// ---------------------------------------------------------------
// 3. CNN LAYER (1D Convolution + ReLU)
//    Input:  signal[INPUT_WIDTH]
//    Weights: W[CNN_FILTERS][CNN_KERNEL_W]  (no input channel dim, 1-channel)
//    Bias:    b[CNN_FILTERS]
//    Output: feature_map[CNN_FILTERS][CNN_OUT_LEN]
// ---------------------------------------------------------------
std::vector<std::vector<int>> cnn_layer(
    const std::vector<int>& input,
    const std::vector<int>& W,   // size = CNN_FILTERS * CNN_KERNEL_W
    const std::vector<int>& b)   // size = CNN_FILTERS
{
    // Output: [CNN_FILTERS][CNN_OUT_LEN]
    std::vector<std::vector<int>> out(CNN_FILTERS, std::vector<int>(CNN_OUT_LEN, 0));

    for (int f = 0; f < CNN_FILTERS; f++) {
        for (int t = 0; t < CNN_OUT_LEN; t++) {
            long long acc = 0;
            for (int k = 0; k < CNN_KERNEL_W; k++) {
                // W layout: [filter][kernel_pos] -> row-major index: f * CNN_KERNEL_W + k
                int w_idx = f * CNN_KERNEL_W + k;
                acc += (long long)input[t + k] * (long long)W[w_idx];
            }
            // Scale back + bias + ReLU
            acc = (acc >> FRAC_BITS) + b[f];
            out[f][t] = relu(sat16(acc));
        }
    }
    return out;
}

// ---------------------------------------------------------------
// 4. LSTM CELL (single time step)
//    Computes one step of an LSTM given input x, prev hidden h, prev cell c
//
//    Gates (standard):
//      i = sigmoid(Wi*x + Ui*h + bi)
//      f = sigmoid(Wf*x + Uf*h + bf)
//      g = tanh   (Wg*x + Ug*h + bg)
//      o = sigmoid(Wo*x + Uo*h + bo)
//      c_new = f*c + i*g
//      h_new = o * tanh(c_new)
// ---------------------------------------------------------------
struct LSTMWeights {
    std::vector<int> Wi, Wf, Wg, Wo;  // Input weights  [LSTM_UNITS x INPUT_DIM]
    std::vector<int> Ui, Uf, Ug, Uo;  // Recurrent weights [LSTM_UNITS x LSTM_UNITS]
    std::vector<int> bi, bf, bg, bo;  // Biases [LSTM_UNITS]
    int input_dim;
};

void lstm_cell(
    const std::vector<int>& x,        // input [input_dim]
    std::vector<int>& h,              // hidden state [LSTM_UNITS], in/out
    std::vector<int>& c,              // cell state   [LSTM_UNITS], in/out
    const LSTMWeights& W)
{
    int units = LSTM_UNITS;

    for (int n = 0; n < units; n++) {
        long long Ix = 0, Fx = 0, Gx = 0, Ox = 0; // Input contributions
        long long Ih = 0, Fh = 0, Gh = 0, Oh = 0; // Recurrent contributions

        // Input -> gate (W * x)
        for (int j = 0; j < W.input_dim; j++) {
            Ix += (long long)W.Wi[n * W.input_dim + j] * x[j];
            Fx += (long long)W.Wf[n * W.input_dim + j] * x[j];
            Gx += (long long)W.Wg[n * W.input_dim + j] * x[j];
            Ox += (long long)W.Wo[n * W.input_dim + j] * x[j];
        }
        // Recurrent (U * h)
        for (int j = 0; j < units; j++) {
            Ih += (long long)W.Ui[n * units + j] * h[j];
            Fh += (long long)W.Uf[n * units + j] * h[j];
            Gh += (long long)W.Ug[n * units + j] * h[j];
            Oh += (long long)W.Uo[n * units + j] * h[j];
        }

        // Scale + bias
        int gate_i = sat16(((Ix + Ih) >> FRAC_BITS) + W.bi[n]);
        int gate_f = sat16(((Fx + Fh) >> FRAC_BITS) + W.bf[n]);
        int gate_g = sat16(((Gx + Gh) >> FRAC_BITS) + W.bg[n]);
        int gate_o = sat16(((Ox + Oh) >> FRAC_BITS) + W.bo[n]);

        // Activations
        int i_act = fxp_sigmoid(gate_i);
        int f_act = fxp_sigmoid(gate_f);
        int g_act = fxp_tanh(gate_g);
        int o_act = fxp_sigmoid(gate_o);

        // Cell state: c_new = f*c + i*g
        int fc = fxp_mul(f_act, c[n]);
        int ig = fxp_mul(i_act, g_act);
        c[n] = fxp_add(fc, ig);

        // Hidden: h_new = o * tanh(c_new)
        h[n] = fxp_mul(o_act, fxp_tanh(c[n]));
    }
}

// ---------------------------------------------------------------
// 5. BiLSTM LAYER
//    Runs Forward LSTM left->right and Backward LSTM right->left
//    over CNN feature sequence, then concatenates final hidden states
//    Output: [2 * LSTM_UNITS] = [h_forward | h_backward]
// ---------------------------------------------------------------
std::vector<int> bilstm_layer(
    const std::vector<std::vector<int>>& cnn_out,  // [CNN_FILTERS][CNN_OUT_LEN]
    const LSTMWeights& fwd,
    const LSTMWeights& bwd)
{
    // Flatten CNN output at each time step -> sequence of input vectors
    // At time t: x_t = [cnn_out[0][t], cnn_out[1][t], ..., cnn_out[CNN_FILTERS-1][t]]
    int seq_len = CNN_OUT_LEN;
    int x_dim   = CNN_FILTERS;

    // Forward pass
    std::vector<int> h_fwd(LSTM_UNITS, 0);
    std::vector<int> c_fwd(LSTM_UNITS, 0);
    for (int t = 0; t < seq_len; t++) {
        std::vector<int> x_t(x_dim);
        for (int f = 0; f < x_dim; f++) x_t[f] = cnn_out[f][t];
        lstm_cell(x_t, h_fwd, c_fwd, fwd);
    }

    // Backward pass (right -> left)
    std::vector<int> h_bwd(LSTM_UNITS, 0);
    std::vector<int> c_bwd(LSTM_UNITS, 0);
    for (int t = seq_len - 1; t >= 0; t--) {
        std::vector<int> x_t(x_dim);
        for (int f = 0; f < x_dim; f++) x_t[f] = cnn_out[f][t];
        lstm_cell(x_t, h_bwd, c_bwd, bwd);
    }

    // Concatenate final hidden states: [h_fwd | h_bwd]
    std::vector<int> bilstm_out;
    bilstm_out.insert(bilstm_out.end(), h_fwd.begin(), h_fwd.end());
    bilstm_out.insert(bilstm_out.end(), h_bwd.begin(), h_bwd.end());
    return bilstm_out;  // size = BILSTM_SIZE = 2*LSTM_UNITS
}

// ---------------------------------------------------------------
// 6. DENSE OUTPUT LAYER
//    Same as golden model DSP MAC unit
//    input: [BILSTM_SIZE], W: [OUTPUT_SIZE x BILSTM_SIZE], b: [OUTPUT_SIZE]
// ---------------------------------------------------------------
std::vector<int> dense_layer(
    const std::vector<int>& input,
    const std::vector<int>& W,
    const std::vector<int>& b,
    int out_size,
    bool use_relu = false)
{
    std::vector<int> out(out_size);
    for (int n = 0; n < out_size; n++) {
        long long acc = 0;
        for (int j = 0; j < (int)input.size(); j++) {
            acc += (long long)W[n * input.size() + j] * (long long)input[j];
        }
        acc = (acc >> FRAC_BITS) + b[n];
        if (use_relu && acc < 0) acc = 0;
        out[n] = sat16(acc);
    }
    return out;
}

// ---------------------------------------------------------------
// 7. LOAD LSTM WEIGHTS HELPER
// ---------------------------------------------------------------
LSTMWeights load_lstm_weights(const std::string& prefix, int input_dim) {
    LSTMWeights W;
    W.input_dim = input_dim;
    W.Wi = read_file(prefix + "_Wi.txt");
    W.Wf = read_file(prefix + "_Wf.txt");
    W.Wg = read_file(prefix + "_Wg.txt");
    W.Wo = read_file(prefix + "_Wo.txt");
    W.Ui = read_file(prefix + "_Ui.txt");
    W.Uf = read_file(prefix + "_Uf.txt");
    W.Ug = read_file(prefix + "_Ug.txt");
    W.Uo = read_file(prefix + "_Uo.txt");
    W.bi = read_file(prefix + "_bi.txt");
    W.bf = read_file(prefix + "_bf.txt");
    W.bg = read_file(prefix + "_bg.txt");
    W.bo = read_file(prefix + "_bo.txt");
    return W;
}

// ---------------------------------------------------------------
// 8. MAIN TESTBENCH
// ---------------------------------------------------------------
int main() {
    std::cout << "=============================================" << std::endl;
    std::cout << " BiLSTM-CNN EQUALIZER HARDWARE SIMULATION   " << std::endl;
    std::cout << " Fixed-Point Q1." << FRAC_BITS << " Format             " << std::endl;
    std::cout << "=============================================" << std::endl;

    std::cout << "\n[CFG] Network Dimensions:" << std::endl;
    std::cout << "  Input width    : " << INPUT_WIDTH   << " (I+Q samples)" << std::endl;
    std::cout << "  CNN filters    : " << CNN_FILTERS   << std::endl;
    std::cout << "  CNN kernel     : " << CNN_KERNEL_W  << std::endl;
    std::cout << "  CNN out length : " << CNN_OUT_LEN   << std::endl;
    std::cout << "  LSTM units     : " << LSTM_UNITS    << " per direction" << std::endl;
    std::cout << "  BiLSTM size    : " << BILSTM_SIZE   << " (concatenated)" << std::endl;
    std::cout << "  Output size    : " << OUTPUT_SIZE   << " (I, Q)" << std::endl;

    // --- Load ROM Parameters ---
    std::cout << "\n[ROM] Loading weight files..." << std::endl;
    std::vector<int> CNN_W = read_file("CNN_W.txt");
    std::vector<int> CNN_b = read_file("CNN_b.txt");

    LSTMWeights fwd_weights = load_lstm_weights("LSTM_F", CNN_FILTERS);
    LSTMWeights bwd_weights = load_lstm_weights("LSTM_B", CNN_FILTERS);

    std::vector<int> DENSE_W = read_file("DENSE_W.txt");
    std::vector<int> DENSE_b = read_file("DENSE_b.txt");

    // --- Load Input Stimuli ---
    std::cout << "\n[SIM] Loading input stimuli..." << std::endl;
    std::vector<int> stream_in = read_file("input_stimuli.txt");

    int num_cycles = stream_in.size() / INPUT_WIDTH;
    std::cout << "[SIM] Processing " << num_cycles << " cycles..." << std::endl;

    // --- Open Output File ---
    std::ofstream file_out("sim_data/output_integers.txt");
    if (!file_out.is_open()) {
        std::cerr << "[ERR] Cannot open output file" << std::endl;
        return 1;
    }

    // --- Main Processing Loop ---
    for (int t = 0; t < num_cycles; t++) {
        // 1. Latch Input Window
        std::vector<int> window(INPUT_WIDTH);
        for (int k = 0; k < INPUT_WIDTH; k++) {
            window[k] = stream_in[t * INPUT_WIDTH + k];
        }

        // 2. CNN Feature Extraction
        auto cnn_out = cnn_layer(window, CNN_W, CNN_b);

        // 3. BiLSTM Sequence Processing
        auto bilstm_out = bilstm_layer(cnn_out, fwd_weights, bwd_weights);

        // 4. Dense Output Layer (no activation for regression)
        auto result = dense_layer(bilstm_out, DENSE_W, DENSE_b, OUTPUT_SIZE, false);

        // 5. Write Result (I Q)
        file_out << result[0] << " " << result[1] << "\n";

        if ((t + 1) % 1000 == 0) {
            std::cout << "[SIM] Cycle " << (t + 1) << "/" << num_cycles << " done" << std::endl;
        }
    }

    file_out.close();
    std::cout << "\n[SIM] Results written to sim_data/output_integers.txt" << std::endl;
    std::cout << "=============================================" << std::endl;
    std::cout << " SIMULATION COMPLETE                         " << std::endl;
    std::cout << "=============================================" << std::endl;
    return 0;
}
