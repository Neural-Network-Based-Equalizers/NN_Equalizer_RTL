/* =============================================================================
 *  BiLSTM + CNN EQUALIZER  —  BIT-EXACT FIXED-POINT SIMULATOR
 *  RTL-Friendly C++ Golden Model
 *
 *  Architecture  (from paper / image):
 *    Input  : [81, 2]  (81 received symbols, each as I + Q features)
 *    Layer 1: Bidirectional LSTM  (35 units/direction → 70 concat)  → [81, 70]
 *    Layer 2: Bidirectional LSTM  (35 units/direction → 70 concat)  → [81, 70]
 *    Layer 3: 1D-CNN  (kernel=21, filters=2, padding=valid)         → [61,  2]
 *    Output : [61, 2]  (61 recovered symbols, each as δI + δQ)
 *
 *  Fixed-Point:
 *    Format  : Q1.14  (1 sign bit, 1 integer bit, 14 fractional bits)
 *    Width   : 16-bit signed integers  [-32768 .. 32767]
 *    Accum   : 64-bit signed (avoids overflow during MAC)
 *    tanh/sigmoid: piecewise-linear look-up table (LUT)
 *
 *  Weight files expected in  sim_data/weights_bilstm/ :
 *    L1_forward_W.txt      — BiLSTM1 fwd input  kernel  [2,  140]  (4 gates)
 *    L1_forward_RW.txt     — BiLSTM1 fwd recurrent kernel [35,140]
 *    L1_forward_b.txt      — BiLSTM1 fwd bias   [140]
 *    L1_backward_W.txt     — BiLSTM1 bwd input  kernel  [2,  140]
 *    L1_backward_RW.txt    — BiLSTM1 bwd recurrent kernel [35,140]
 *    L1_backward_b.txt     — BiLSTM1 bwd bias   [140]
 *    L2_forward_W.txt      — BiLSTM2 fwd input  kernel  [70, 140]
 *    L2_forward_RW.txt     — BiLSTM2 fwd recurrent kernel [35,140]
 *    L2_forward_b.txt      — BiLSTM2 fwd bias   [140]
 *    L2_backward_W.txt     — BiLSTM2 bwd input  kernel  [70, 140]
 *    L2_backward_RW.txt    — BiLSTM2 bwd recurrent kernel [35,140]
 *    L2_backward_b.txt     — BiLSTM2 bwd bias   [140]
 *    L3_W.txt              — CNN kernel  [21, 70, 2]  (flattened)
 *    L3_b.txt              — CNN bias    [2]
 *
 *  I/O files (in sim_data/):
 *    input_stimuli.txt     — integers: rows of (I Q) pairs, 81 per sample
 *    output_integers.txt   — integers: rows of (I Q), 61 per sample
 * ============================================================================= */

#include <iostream>
#include <fstream>
#include <sstream>
#include <vector>
#include <string>
#include <cmath>
#include <algorithm>
#include <cassert>
#include <cstdint>

// =============================================================================
//  HARDWARE CONSTANTS
// =============================================================================
static const int FRAC_BITS  = 14;
static const int SCALE_Q    = 1 << FRAC_BITS;   // 16384
static const int MAX_INT16  =  32767;
static const int MIN_INT16  = -32768;

// Network dimensions (compile-time constants → map to hardware parameters)
static const int INPUT_LEN   = 81;   // symbols per input window
static const int OUTPUT_LEN  = 61;   // symbols recovered per window
static const int N_FEATURES  =  2;   // I, Q features per symbol
static const int N_H         = 35;   // LSTM hidden units per direction
static const int N_CONCAT    = N_H * 2;           // = 70  (bidir output)
static const int KERNEL_SIZE = INPUT_LEN - OUTPUT_LEN + 1; // = 21
static const int N_FILTERS   =  2;   // CNN output filters (I and Q)
static const int LSTM1_IN    = N_FEATURES;         // 2
static const int LSTM2_IN    = N_CONCAT;           // 70

// =============================================================================
//  UTILITY — FIXED-POINT SATURATION
// =============================================================================
static inline int16_t sat16(int64_t x)
{
    if (x >  MAX_INT16) return (int16_t) MAX_INT16;
    if (x <  MIN_INT16) return (int16_t) MIN_INT16;
    return (int16_t)x;
}

// =============================================================================
//  ACTIVATION LOOK-UP TABLES  (piecewise-linear, 256-entry, Q1.14 domain)
//
//  RTL implementation: these become ROM blocks inferred from the arrays.
//  The LUTs are indexed by the integer portion of the Q1.14 value mapped
//  into [-8, +8] range (the useful saturation range for tanh/sigmoid).
//
//  Strategy:
//    - Pre-compute 512 points over [-8, 8] in floating-point at startup.
//    - Store as Q1.14 integers → act as ROM content.
//    - For an input x (Q1.14), index = clamp((x + 8*16384) / (16384/32), 0, 511)
// =============================================================================

static const int  LUT_SIZE    = 512;
static const int  LUT_IN_MIN  = -8;     // input range minimum
static const int  LUT_IN_MAX  =  8;     // input range maximum

// Tables are populated once in build_luts()
static int16_t tanh_lut[LUT_SIZE];
static int16_t sigm_lut[LUT_SIZE];

static void build_luts()
{
    for (int i = 0; i < LUT_SIZE; ++i) {
        double x = LUT_IN_MIN + (double)i * (LUT_IN_MAX - LUT_IN_MIN) / (LUT_SIZE - 1);
        tanh_lut[i] = sat16((int64_t)std::round(std::tanh(x) * SCALE_Q));
        sigm_lut[i] = sat16((int64_t)std::round(1.0 / (1.0 + std::exp(-x)) * SCALE_Q));
    }
}

// Look up an activation function for a Q1.14 value x
static inline int16_t lut_lookup(const int16_t* lut, int32_t x_q14)
{
    // Map x_q14 ∈ [-8*SCALE_Q, +8*SCALE_Q] → index ∈ [0, LUT_SIZE-1]
    int64_t range = (int64_t)(LUT_IN_MAX - LUT_IN_MIN) * SCALE_Q; // 8*2*16384
    int64_t shifted = (int64_t)x_q14 - (int64_t)(LUT_IN_MIN * SCALE_Q); // x - (-8*16384)
    int64_t idx64   = shifted * (LUT_SIZE - 1) / range;
    int     idx     = (int)std::min(std::max(idx64, (int64_t)0), (int64_t)(LUT_SIZE - 1));
    return lut[idx];
}

static inline int16_t act_tanh(int32_t x_q14) { return lut_lookup(tanh_lut, x_q14); }
static inline int16_t act_sigm(int32_t x_q14) { return lut_lookup(sigm_lut, x_q14); }

// =============================================================================
//  FILE I/O
// =============================================================================
static std::vector<int> read_file(const std::string& path)
{
    std::vector<int> data;
    std::ifstream f(path);
    if (!f.is_open()) {
        std::cerr << "[ERR] Cannot open: " << path << std::endl;
        std::exit(1);
    }
    int v;
    while (f >> v) data.push_back(v);
    return data;
}

// =============================================================================
//  WEIGHT CONTAINER
// =============================================================================
struct LSTMWeights {
    // Input kernel    : [input_size × (4*N_H)]  row-major
    // Recurrent kernel: [N_H        × (4*N_H)]  row-major
    // Bias            : [4*N_H]
    // Gate order (Keras): i, f, c, o  (input, forget, cell, output)
    std::vector<int16_t> W;   // input kernel
    std::vector<int16_t> RW;  // recurrent kernel
    std::vector<int16_t> b;   // bias
    int input_size;
    int units;                // = N_H

    void load(const std::string& dir, const std::string& prefix, int in_size, int n_units)
    {
        input_size = in_size;
        units      = n_units;

        auto raw_W  = read_file(dir + "/" + prefix + "_W.txt");
        auto raw_RW = read_file(dir + "/" + prefix + "_RW.txt");
        auto raw_b  = read_file(dir + "/" + prefix + "_b.txt");

        W.resize(raw_W.size());
        for (size_t i = 0; i < raw_W.size();  ++i) W[i]  = sat16(raw_W[i]);
        RW.resize(raw_RW.size());
        for (size_t i = 0; i < raw_RW.size(); ++i) RW[i] = sat16(raw_RW[i]);
        b.resize(raw_b.size());
        for (size_t i = 0; i < raw_b.size();  ++i) b[i]  = sat16(raw_b[i]);
    }
};

struct CNNWeights {
    // kernel: [kernel_size × in_channels × out_filters]  row-major
    // bias  : [out_filters]
    std::vector<int16_t> W;
    std::vector<int16_t> b;

    void load(const std::string& dir, const std::string& prefix)
    {
        auto raw_W = read_file(dir + "/" + prefix + "_W.txt");
        auto raw_b = read_file(dir + "/" + prefix + "_b.txt");
        W.resize(raw_W.size());
        for (size_t i = 0; i < raw_W.size(); ++i) W[i] = sat16(raw_W[i]);
        b.resize(raw_b.size());
        for (size_t i = 0; i < raw_b.size(); ++i) b[i] = sat16(raw_b[i]);
    }
};

// =============================================================================
//  LSTM CELL  — single time-step
//
//  Equations (standard Keras order: i, f, c, o):
//    z  = W·x + RW·h_prev + b          (linear pre-activation vector, 4*units)
//    i  = sigmoid(z[0*units : 1*units])
//    f  = sigmoid(z[1*units : 2*units])
//    g  = tanh   (z[2*units : 3*units])
//    o  = sigmoid(z[3*units : 4*units])
//    c  = f ⊙ c_prev + i ⊙ g
//    h  = o ⊙ tanh(c)
//
//  All values in Q1.14 (16-bit).
//  Products are computed in 64-bit accumulator, shifted right by FRAC_BITS,
//  then saturated back to 16-bit before activation.
// =============================================================================
static void lstm_cell(
    const std::vector<int16_t>& x,      // [input_size]  Q1.14
    std::vector<int16_t>&       h,      // [units]       Q1.14  in/out
    std::vector<int16_t>&       c,      // [units]       Q1.14  in/out
    const LSTMWeights&          wts)
{
    int units      = wts.units;
    int input_size = wts.input_size;
    int gates      = 4 * units;

    // --- 1. Linear: z = W·x + RW·h + b  (accumulated in 64-bit) ---
    std::vector<int64_t> z(gates, 0);

    // W·x
    for (int g = 0; g < gates; ++g) {
        int64_t acc = 0;
        for (int k = 0; k < input_size; ++k) {
            // Weight layout: W[k * gates + g]
            acc += (int64_t)x[k] * (int64_t)wts.W[k * gates + g];
        }
        z[g] = acc;
    }
    // RW·h
    for (int g = 0; g < gates; ++g) {
        int64_t acc = 0;
        for (int k = 0; k < units; ++k) {
            acc += (int64_t)h[k] * (int64_t)wts.RW[k * gates + g];
        }
        z[g] += acc;
    }
    // Shift back to Q1.14, add bias
    for (int g = 0; g < gates; ++g) {
        z[g] = (z[g] >> FRAC_BITS) + (int64_t)wts.b[g];
    }

    // --- 2. Gate activations ---
    //  i = z[0..units-1]    sigmoid
    //  f = z[1*units..2u-1] sigmoid
    //  g = z[2*units..3u-1] tanh
    //  o = z[3*units..4u-1] sigmoid
    std::vector<int16_t> ig(units), fg(units), gg(units), og(units);
    for (int u = 0; u < units; ++u) {
        ig[u] = act_sigm((int32_t)std::min(std::max(z[0*units + u], (int64_t)MIN_INT16), (int64_t)MAX_INT16));
        fg[u] = act_sigm((int32_t)std::min(std::max(z[1*units + u], (int64_t)MIN_INT16), (int64_t)MAX_INT16));
        gg[u] = act_tanh((int32_t)std::min(std::max(z[2*units + u], (int64_t)MIN_INT16), (int64_t)MAX_INT16));
        og[u] = act_sigm((int32_t)std::min(std::max(z[3*units + u], (int64_t)MIN_INT16), (int64_t)MAX_INT16));
    }

    // --- 3. Cell state: c = f ⊙ c_prev + i ⊙ g ---
    for (int u = 0; u < units; ++u) {
        int64_t fc  = ((int64_t)fg[u] * (int64_t)c[u]) >> FRAC_BITS;   // f * c_prev
        int64_t ig_ = ((int64_t)ig[u] * (int64_t)gg[u]) >> FRAC_BITS;  // i * g
        c[u] = sat16(fc + ig_);
    }

    // --- 4. Hidden state: h = o ⊙ tanh(c) ---
    for (int u = 0; u < units; ++u) {
        int16_t tc = act_tanh((int32_t)c[u]);
        h[u] = sat16(((int64_t)og[u] * (int64_t)tc) >> FRAC_BITS);
    }
}

// =============================================================================
//  BIDIRECTIONAL LSTM LAYER
//
//  Given an input sequence of shape [seq_len, input_size]:
//    - Run forward LSTM  → fwd_h[t]  for t = 0..seq_len-1
//    - Run backward LSTM → bwd_h[t]  for t = seq_len-1..0
//    - Concatenate       → out[t] = [fwd_h[t] | bwd_h[t]]  [seq_len, 2*units]
// =============================================================================
static std::vector<std::vector<int16_t>> bilstm_layer(
    const std::vector<std::vector<int16_t>>& input_seq,  // [seq_len][input_size]
    const LSTMWeights& fwd_wts,
    const LSTMWeights& bwd_wts)
{
    int seq_len    = (int)input_seq.size();
    int units      = fwd_wts.units;
    int out_size   = 2 * units;

    // Forward pass
    std::vector<std::vector<int16_t>> fwd_h(seq_len, std::vector<int16_t>(units, 0));
    {
        std::vector<int16_t> h(units, 0);
        std::vector<int16_t> c(units, 0);
        for (int t = 0; t < seq_len; ++t) {
            lstm_cell(input_seq[t], h, c, fwd_wts);
            fwd_h[t] = h;
        }
    }

    // Backward pass
    std::vector<std::vector<int16_t>> bwd_h(seq_len, std::vector<int16_t>(units, 0));
    {
        std::vector<int16_t> h(units, 0);
        std::vector<int16_t> c(units, 0);
        for (int t = seq_len - 1; t >= 0; --t) {
            lstm_cell(input_seq[t], h, c, bwd_wts);
            bwd_h[t] = h;
        }
    }

    // Concatenate [fwd | bwd]
    std::vector<std::vector<int16_t>> output(seq_len, std::vector<int16_t>(out_size, 0));
    for (int t = 0; t < seq_len; ++t) {
        for (int u = 0; u < units; ++u) {
            output[t][u]         = fwd_h[t][u];
            output[t][units + u] = bwd_h[t][u];
        }
    }
    return output;
}

// =============================================================================
//  1D CNN LAYER  (valid padding)
//
//  Input : [seq_in,  in_channels]
//  Kernel: [kernel_size, in_channels, out_filters]
//  Output: [seq_in - kernel_size + 1,  out_filters]   (valid convolution)
//
//  For each output position p and filter f:
//    out[p][f] = Σ_{k=0}^{K-1} Σ_{c=0}^{C-1}  input[p+k][c] * W[k,c,f]  +  b[f]
//
//  Weight layout in file (Keras Conv1D default):  W[k, c, f]  → index = k*C*F + c*F + f
// =============================================================================
static std::vector<std::vector<int16_t>> conv1d_layer(
    const std::vector<std::vector<int16_t>>& input_seq,  // [seq_in][in_ch]
    const CNNWeights& wts,
    int kernel_size,
    int in_channels,
    int out_filters)
{
    int seq_in  = (int)input_seq.size();
    int seq_out = seq_in - kernel_size + 1;

    std::vector<std::vector<int16_t>> output(seq_out, std::vector<int16_t>(out_filters, 0));

    for (int p = 0; p < seq_out; ++p) {
        for (int f = 0; f < out_filters; ++f) {
            int64_t acc = (int64_t)wts.b[f];   // start with bias (already Q1.14)
            for (int k = 0; k < kernel_size; ++k) {
                for (int c = 0; c < in_channels; ++c) {
                    int w_idx = k * in_channels * out_filters + c * out_filters + f;
                    acc += (int64_t)input_seq[p + k][c] * (int64_t)wts.W[w_idx];
                }
            }
            // Scale back (products are Q2.28, bias already Q1.14, shift to Q1.14)
            // Note: MAC products are Q1.14 * Q1.14 = Q2.28 — shift by FRAC_BITS
            // Bias was NOT multiplied so subtract one shift
            acc = (acc - (int64_t)wts.b[f]) >> FRAC_BITS;  // products only
            acc += (int64_t)wts.b[f];                       // add bias back in Q1.14
            output[p][f] = sat16(acc);
        }
    }
    return output;
}

// =============================================================================
//  TOP-LEVEL INFERENCE
// =============================================================================
struct BiLSTM_CNN_Model {
    LSTMWeights bilstm1_fwd, bilstm1_bwd;
    LSTMWeights bilstm2_fwd, bilstm2_bwd;
    CNNWeights  cnn;

    void load(const std::string& weight_dir)
    {
        bilstm1_fwd.load(weight_dir, "L1_forward",  LSTM1_IN, N_H);
        bilstm1_bwd.load(weight_dir, "L1_backward", LSTM1_IN, N_H);
        bilstm2_fwd.load(weight_dir, "L2_forward",  LSTM2_IN, N_H);
        bilstm2_bwd.load(weight_dir, "L2_backward", LSTM2_IN, N_H);
        cnn.load(weight_dir, "L3");
    }

    // Forward pass for one input window [INPUT_LEN, N_FEATURES] → [OUTPUT_LEN, N_FILTERS]
    std::vector<std::vector<int16_t>> forward(
        const std::vector<std::vector<int16_t>>& input_seq)  // [81][2]
    {
        // Layer 1: BiLSTM  →  [81, 70]
        auto h1 = bilstm_layer(input_seq, bilstm1_fwd, bilstm1_bwd);

        // Layer 2: BiLSTM  →  [81, 70]
        auto h2 = bilstm_layer(h1, bilstm2_fwd, bilstm2_bwd);

        // Layer 3: 1D-CNN  →  [61, 2]
        auto out = conv1d_layer(h2, cnn, KERNEL_SIZE, N_CONCAT, N_FILTERS);

        return out;   // [OUTPUT_LEN][N_FILTERS]
    }
};

// =============================================================================
//  MAIN TESTBENCH
// =============================================================================
int main(int argc, char* argv[])
{
    std::cout << "=====================================================" << std::endl;
    std::cout << "  BiLSTM+CNN EQUALIZER  —  Fixed-Point RTL Simulator" << std::endl;
    std::cout << "=====================================================" << std::endl;
    std::cout << "  Architecture:" << std::endl;
    std::cout << "    Input      : [" << INPUT_LEN << ", " << N_FEATURES << "]" << std::endl;
    std::cout << "    BiLSTM x2  :  " << N_H << " units/dir → " << N_CONCAT << " concat" << std::endl;
    std::cout << "    Conv1D     :  kernel=" << KERNEL_SIZE << ", filters=" << N_FILTERS << std::endl;
    std::cout << "    Output     : [" << OUTPUT_LEN << ", " << N_FILTERS << "]" << std::endl;
    std::cout << "  Fixed-Point : Q1.14  (FRAC_BITS=" << FRAC_BITS << ")" << std::endl;
    std::cout << "=====================================================" << std::endl;

    // 0. Build activation LUTs (these become ROMs in RTL)
    build_luts();
    std::cout << "[OK] Activation LUTs built (" << LUT_SIZE << " entries each)" << std::endl;

    // 1. Load weights
    const std::string weight_dir = "../../sim_data/weights_bilstm";
    BiLSTM_CNN_Model model;
    model.load(weight_dir);
    std::cout << "[OK] Weights loaded from " << weight_dir << std::endl;

    // 2. Load input stimuli
    //    File layout: one integer per line, each sample is INPUT_LEN * N_FEATURES ints
    //    (I₀ Q₀  I₁ Q₁  ... I₈₀ Q₈₀  — interleaved)
    const std::string stim_path = "../../sim_data/weights_bilstm/input_stimuli.txt";
    auto raw_in = read_file(stim_path);
    int frame_size  = INPUT_LEN * N_FEATURES;
    int num_samples = (int)raw_in.size() / frame_size;
    std::cout << "[OK] Input stimuli: " << num_samples << " samples  ("
              << raw_in.size() << " integers)" << std::endl;

    // 3. Open output file
    const std::string out_path = "../../sim_data/weights_bilstm/output_integers.txt";
    std::ofstream fout(out_path);
    if (!fout.is_open()) {
        std::cerr << "[ERR] Cannot open output: " << out_path << std::endl;
        return 1;
    }

    // 4. Process sample by sample
    std::cout << "Processing " << num_samples << " samples..." << std::endl;

    for (int s = 0; s < num_samples; ++s)
    {
        // 4a. Build input sequence [INPUT_LEN][N_FEATURES]
        std::vector<std::vector<int16_t>> input_seq(INPUT_LEN,
                                                    std::vector<int16_t>(N_FEATURES, 0));
        for (int t = 0; t < INPUT_LEN; ++t) {
            for (int f = 0; f < N_FEATURES; ++f) {
                int idx = s * frame_size + t * N_FEATURES + f;
                input_seq[t][f] = sat16(raw_in[idx]);
            }
        }

        // 4b. Run inference
        auto output_seq = model.forward(input_seq);  // [OUTPUT_LEN][N_FILTERS]

        // 4c. Write output: OUTPUT_LEN rows of N_FILTERS integers
        //     (I Q per recovered symbol, 61 rows per sample)
        for (int t = 0; t < OUTPUT_LEN; ++t) {
            for (int f = 0; f < N_FILTERS; ++f) {
                fout << (int)output_seq[t][f];
                if (f < N_FILTERS - 1) fout << " ";
            }
            fout << "\n";
        }

        // Progress
        if ((s + 1) % 100 == 0 || s == num_samples - 1) {
            std::cout << "  [" << (s + 1) << "/" << num_samples << "]\r" << std::flush;
        }
    }

    fout.close();
    std::cout << std::endl;
    std::cout << "=====================================================" << std::endl;
    std::cout << "  Output written to: " << out_path << std::endl;
    std::cout << "  Total output rows : " << num_samples * OUTPUT_LEN << std::endl;
    std::cout << "  SIMULATION COMPLETE" << std::endl;
    std::cout << "=====================================================" << std::endl;
    return 0;
}

/* =============================================================================
 *  RTL IMPLEMENTATION NOTES
 *  ============================================================================
 *
 *  This C++ simulator is structured to map directly to synthesisable RTL.
 *  Below is a layer-by-layer guide for the FPGA/ASIC implementation:
 *
 *  ┌─────────────────────────────────────────────────────────────────────────┐
 *  │  1. FIXED-POINT FORMAT                                                  │
 *  │     • All weights, activations, cell/hidden states : 16-bit signed      │
 *  │       (std::int16_t  →  std_logic_vector(15 downto 0) / sc_int<16>)    │
 *  │     • MAC accumulator                               : 64-bit signed     │
 *  │       (std::int64_t  →  sc_int<64> or split regs)                      │
 *  │     • After each MAC, arithmetic-right-shift by FRAC_BITS (14)         │
 *  │       to return to Q1.14.                                               │
 *  │     • Saturation logic: simple comparator + mux to clamp to ±32767.    │
 *  ├─────────────────────────────────────────────────────────────────────────┤
 *  │  2. WEIGHT ROMs                                                         │
 *  │     • Each weight matrix → Block RAM (BRAM) or distributed ROM.        │
 *  │     • BiLSTM1 fwd  W  : 2×140  = 280 words × 16-bit                   │
 *  │     • BiLSTM1 fwd  RW : 35×140 = 4900 words × 16-bit                  │
 *  │     • BiLSTM1 fwd  b  : 140    words × 16-bit                          │
 *  │     • (×2 for bwd,  ×2 for layer 2)                                    │
 *  │     • CNN kernel       : 21×70×2 = 2940 words × 16-bit                 │
 *  ├─────────────────────────────────────────────────────────────────────────┤
 *  │  3. ACTIVATION LUTs  (tanh / sigmoid)                                  │
 *  │     • ROM with 512 entries × 16-bit each.                              │
 *  │     • Input → linear address mapping (clamp + scale).                  │
 *  │     • Single-cycle lookup (combinational or 1-cycle registered).       │
 *  │     • Tanh ROM and Sigmoid ROM are independent.                         │
 *  ├─────────────────────────────────────────────────────────────────────────┤
 *  │  4. LSTM CELL  (DSP Slice Mapping)                                      │
 *  │     • MAC unit: DSP48E2 (Xilinx) or equivalent.                        │
 *  │       - A port  (18-bit pre-adder) ← weight                            │
 *  │       - B port  (18-bit)           ← activation                        │
 *  │       - P port  (48-bit accumulator) pre-scaled and saturated           │
 *  │     • One DSP per gate per unit, or time-multiplexed over units.       │
 *  │     • For N_H=35: 4 gates × 35 neurons = 140 MACs per time-step.      │
 *  │     • Pipelined over INPUT_LEN=81 time steps.                          │
 *  │  Gate computation order per time-step:                                  │
 *  │     Stage 1: z = W·x + RW·h                (MAC accumulation)          │
 *  │     Stage 2: z += b                         (bias add)                  │
 *  │     Stage 3: [i,f,g,o] = act(z[0..3*N_H])  (LUT lookup)               │
 *  │     Stage 4: c = f⊙c + i⊙g               (element-wise mul + add)     │
 *  │     Stage 5: h = o⊙tanh(c)               (LUT + mul)                  │
 *  ├─────────────────────────────────────────────────────────────────────────┤
 *  │  5. BIDIRECTIONAL WRAPPER                                               │
 *  │     • Two parallel LSTM cell instances (forward, backward).            │
 *  │     • Forward  : clocked on rising edge, t=0→80.                       │
 *  │     • Backward : loads whole sequence into line buffer (81×16-bit SRAM)│
 *  │                  then runs t=80→0.                                      │
 *  │     • After both pass,  concat outputs into 70-wide bus.               │
 *  │     • Ping-pong buffer between BiLSTM-1 and BiLSTM-2 output.           │
 *  ├─────────────────────────────────────────────────────────────────────────┤
 *  │  6. 1D-CNN LAYER                                                        │
 *  │     • Sliding window over sequence: 81-21+1 = 61 positions.            │
 *  │     • For each position p and filter f:                                 │
 *  │         acc = Σ_{k=0}^{20} Σ_{c=0}^{69} in[p+k][c] * W[k,c,f]        │
 *  │     • Kernel RAM: 21×70×2 = 2940 reads per output position.            │
 *  │     • In hardware: time-multiplex over k (21 cycles), accumulate c     │
 *  │       (70 MACs per k), two filters in parallel or time-muxed.         │
 *  │     • Output: 61 pairs of (I, Q) integers.                             │
 *  ├─────────────────────────────────────────────────────────────────────────┤
 *  │  7. PIPELINE SCHEDULE (suggested)                                       │
 *  │     Cycle 0-80   : Receive and buffer input [81, 2]                    │
 *  │     Cycle 0-80   : BiLSTM-1 forward pass (streaming)                  │
 *  │     Cycle 80-160 : BiLSTM-1 backward pass (from buffer)                │
 *  │     Cycle 160    : Concat → h1_buf [81, 70]                            │
 *  │     Cycle 161-241: BiLSTM-2 forward pass                               │
 *  │     Cycle 241-321: BiLSTM-2 backward pass                              │
 *  │     Cycle 321    : Concat → h2_buf [81, 70]                            │
 *  │     Cycle 322-382: 1D-CNN sliding (61 output positions)                │
 *  │     Cycle 382    : Output [61, 2] ready                                 │
 *  │     Total latency: ~382 clock cycles per 81-symbol window               │
 *  │     Throughput: 1 window / 382 cycles (can pipeline new window         │
 *  │                 if memory banking supports it)                          │
 *  └─────────────────────────────────────────────────────────────────────────┘
 *
 *  Suggested RTL Directory Structure:
 *    rtl/
 *      bilstm_cnn_top.sv       ← Top-level integration
 *      lstm_cell.sv            ← Parameterised LSTM DSP cell
 *      bilstm_layer.sv         ← BiDir wrapper (2× lstm_cell + concat)
 *      conv1d_layer.sv         ← 1D sliding-window convolution
 *      act_lut.sv              ← tanh / sigmoid ROM
 *      mac_unit.sv             ← 16×16→32 MAC with saturation
 *      weight_rom.sv           ← BRAM ROM initialised from .hex files
 *      fixed_point_pkg.sv      ← Q1.14 type definitions and operators
 * ============================================================================= */