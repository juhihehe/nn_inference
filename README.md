# NeuroFPGA

A from-scratch, RTL-level neural network accelerator for handwritten digit recognition (MNIST-style), written in Verilog and targeted at a Zynq FPGA board (ZedBoard, Vivado 2024.2).

The core is a small fully connected network, **64 → 32 → 10**, in **Q8.8 fixed point**, executed by a single shared multiply-accumulate (MAC) unit under a simple FSM. The design trades throughput for area: one MAC, a few small memories, no DSP-heavy parallelism.

---

## Network

| Layer  | Inputs | Outputs | Activation |
|--------|--------|---------|------------|
| Hidden | 64 (8×8 image) | 32 | ReLU |
| Output | 32 | 10 | none (argmax picks the class) |

- Data format: signed 16-bit **Q8.8** for pixels, weights, biases, hidden activations and output scores.
- Accumulator: signed 32-bit (Q16 — product of two Q8.8 values has 16 fractional bits).
- Biases are shifted left by 8 before being loaded into the accumulator so they align with the products.
- After each neuron: arithmetic shift right by 8, saturate to the signed 16-bit range, and (for layer 1) clamp negatives to 0 (ReLU).
- Training is done offline in Python; the trained parameters are exported as `.mem` files.

---

## Repository layout

| File | Purpose |
|------|---------|
| `nn_infer.v` | Top-level inference core: FSM, counters, MAC operand mux, memory addressing, hidden/output storage, argmax hookup |
| `weight_memory.v` | Weight ROM (`DEPTH`, `ADDR_WIDTH`, `INIT_FILE` parameters), synchronous read |
| `bias_memory.v` | Bias ROM, same parameters, synchronous read |
| `input_buffer.v` | Selects one 16-bit pixel from the packed 1024-bit image bus by index |
| `mac_unit.v` | Signed 16×16 → 32 multiplier |
| `argmax.v` | Finds the index of the largest of the 10 packed scores |
| `tb_nn.v` | Self-checking testbench (32 images) |
| `w1_10.mem`, `b1_10.mem`, `w2_10.mem`, `b2_10.mem` | Trained layer-1 / layer-2 weights and biases (hex) |
| `test_inputs_10.mem`, `test_labels_10.mem` | Test images and expected labels (hex) |
| `top_zedboard.v`, `zedboard.xdc` | Board-level wrapper and constraints for the ZedBoard |

---

## `nn_infer` interface

| Port | Dir | Width | Description |
|------|-----|-------|-------------|
| `clk` | in | 1 | Clock (100 MHz used in simulation) |
| `reset` | in | 1 | Synchronous, active-high reset |
| `start` | in | 1 | Pulse for one cycle (while idle) to begin inference |
| `image_pixels` | in | 1024 | 64 pixels × 16 bits. Pixel 0 = bits `[15:0]`, pixel 63 = bits `[1023:1008]`. Hold stable until `done` |
| `prediction` | out | 4 | Predicted digit 0–9, valid when `done` is high and held afterwards |
| `done` | out | 1 | **One-cycle pulse** when the result is ready |
| `busy` | out | 1 | High whenever the FSM is not idle |

> `done` is a single-cycle pulse. Sample it on a clock edge where it is guaranteed stable (the testbench samples on `negedge clk`), or latch it in your wrapper.

---

## How it works

One neuron at a time, one multiply-accumulate per two clock cycles (a request cycle for the synchronous memory read, then a compute cycle).

```
IDLE
 └─ start ─▶ for each of 32 hidden neurons:
               L1_BIAS_REQ → L1_BIAS_WAIT        (load bias into accumulator)
               64 × (L1_MAC_REQ → L1_MAC_WAIT)   (acc += w1[n][i] * pixel[i])
               L1_FINISH                          (>>>8, saturate, ReLU → hidden[n])
           for each of 10 outputs:
               L2_BIAS_REQ → L2_BIAS_WAIT
               32 × (L2_MAC_REQ → L2_MAC_WAIT)   (acc += w2[o][h] * hidden[h])
               L2_FINISH                          (>>>8, saturate → output_scores[o])
           ARGMAX_STATE                           (prediction ← argmax, done pulse)
 └─ back to IDLE
```

Memory layouts (row-major, one row per neuron):

- `W1` address = `hidden_idx * 64 + input_idx` (2048 entries)
- `W2` address = `output_idx * 32 + hidden_idx` (320 entries)
- `B1`: 32 entries, `B2`: 10 entries

### Latency

Measured in simulation: **4862 cycles from the start pulse to `done`**, identical for every image (fixed-latency design).

- Layer 1: 32 × (2 + 64×2 + 1) = 4192 cycles
- Layer 2: 10 × (2 + 32×2 + 1) = 670 cycles

At 100 MHz that is about 48.6 µs per image.

---

## Simulation

The testbench loads the 32 test images and labels, runs each through the core, and compares `prediction` against the expected label. It reports PASS/FAIL per image, the cycle count, and a summary. A 10,000-cycle timeout guards against a hung FSM.

1. Edit the `INIT_FILE` parameters in `nn_infer.v` and the `$readmemh` paths in `tb_nn.v` so they point at your `.mem` files. **The paths are currently hardcoded absolute paths**, so a wrong path leaves the memories uninitialised (`X`) rather than failing loudly.
2. Compile all `.v` files and run `tb_nn` in your simulator (developed with Questa on Linux).

Expected result:

```
Total images : 32
Passed       : 32
Failed       : 0
RESULT: ALL TESTS PASSED
```

### Testbench note

`done` is high for exactly one clock. The wait loop samples on `negedge clk` (the middle of that pulse) and compares `prediction` immediately. Sampling after a `#delay` from the posedge reads `done` after it has already fallen and reports a false timeout on every image.

---

## Results

| Metric | Value |
|--------|-------|
| Simulation test vectors | 32 / 32 correct |
| Latency | 4862 cycles (≈ 48.6 µs @ 100 MHz) |
| Full-test-set accuracy | _TBD, measure and fill in_ |
| LUTs / FFs / DSP / BRAM | _TBD, copy from the Vivado utilisation report_ |
| Timing (WNS) | _TBD, copy from the Vivado timing report_ |

The 32-vector run only checks that the RTL agrees with the reference model on those samples. Run a larger set (and compare against the Python fixed-point model) before quoting an accuracy figure.

