# int8-systolic-accelerator

An **int8 matrix-multiply accelerator** for the Terasic **DE10-Lite** (Intel MAX 10):
an N x N output-stationary systolic array, on-chip operand buffers, an int8
requantisation stage, and a UART command protocol with a **Python host
library** that tiles matrices of any size onto the array.

The kind of engine that sits at the heart of TPU-style ML accelerators, small
enough to understand completely and to fit on a $60 board.

[![CI](https://github.com/kaoukispanos1-hue/int8-systolic-accelerator/actions/workflows/ci.yml/badge.svg)](https://github.com/kaoukispanos1-hue/int8-systolic-accelerator/actions/workflows/ci.yml)

## Status

| Part | State |
|---|---|
| Systolic array + operand banks + run control (`accel_core`) | done, cocotb-verified for N = 1, 4, 8 and K = 1 ... 256 |
| int8 output stage (rounding shift, ReLU, saturation) | done, bit-exact vs Python |
| UART protocol (`uart_cmd`) + full system through the UART pins | done, cocotb end-to-end test |
| Python host library, tiling for any M x K x P | done, tested against a Python device model |
<<<<<<< HEAD
| DE10-Lite build | VHDL-93 clean, Quartus project included, **not yet run on the board** |
| Fmax / resources / measured speed on hardware | not measured yet |
=======
| DE10-Lite build | compiled in Quartus Prime Lite 16.1 for N = 4 and N = 8 (results below), **not yet run on the board** |
| Measured speed on hardware | not measured yet |

Initial version developed with AI assistance; compiled, tested and extended by me.

## Results (Quartus Prime Lite 16.1, 10M50DAF484C7G)

Full design: accelerator, UART, protocol FSM and 7-segment display, KMAX = 256.

| | N = 4 | N = 8 |
|---|---|---|
| Logic elements | 1,906 / 49,760 (4 %) | 5,391 / 49,760 (11 %) |
| Registers | 874 | 3,121 |
| Memory bits | 16,384 / 1,677,312 (1 %) | 32,768 / 1,677,312 (2 %) |
| Embedded multipliers (9-bit) | 16 / 288 | 64 / 288 |
| Fmax, slow 1200 mV 85 °C | 64.89 MHz | 57.55 MHz |

Both builds meet timing on the 50 MHz board clock. The numbers match the design:
N x N PEs use N x N multipliers (one 8 x 8 multiply each), 2N operand banks of 256 bytes
use 2N x 2048 bits, and the registers grow with the PEs (8 + 8 + 32 bits each: 768 at
N = 4, 3,072 at N = 8). Going from 16 to 64 PEs costs about 11 % in Fmax, so peak
throughput rises from 16 x 50 MHz = 0.8 to 64 x 50 MHz = 3.2 GMAC/s at the board clock.
The board build stays at N = 4 (`boards/de10lite/de10lite_accel_top.vhd`).
>>>>>>> 37e01f4f3071b67d287cc56cce14d725a73a8431

## Results (simulation)

```
test_core   N=1, N=4, N=8 : random_shapes PASS (K = 1,2,3,N,7,16,100,255,256)
                            worst_case_accumulation PASS (-128 x -128 x 256 = 4 194 304)
                            requantisation PASS (6 shift / ReLU settings)
                            back_to_back_runs PASS
test_system : info_and_nak PASS, matmul_over_uart PASS (3 problems, int32 + int8 outputs)
test_host   : 10 tests PASS (tiling up to 33x513 @ 513x2)
```

**Cycle count** (measured in the RTL simulation, checked by the tests):
one N x N x K tile takes exactly **K + 2N clock cycles** (K + 2N - 2 array steps
plus one clear and one flush cycle). For N = 4, K = 256 that is 264 cycles,
i.e. 5.3 us at 50 MHz for 4096 multiply-accumulates. On the board the UART
(115200 baud) will dominate end-to-end time by far; see the roadmap.

## Architecture

```mermaid
flowchart LR
  PC[Python host<br/>host/protocol.py] <-- UART 115200 --> RX[uart_rx / uart_tx]
  RX <--> CMD[uart_cmd<br/>protocol FSM]
  CMD -- bytes --> AB[(A row banks<br/>N x K int8)]
  CMD -- bytes --> BB[(B column banks<br/>K x N int8)]
  AB -- "row i read at address t-i" --> SA[N x N systolic array<br/>32-bit accumulators]
  BB -- "column j read at address t-j" --> SA
  SA --> Q[requantise<br/>shift, ReLU, saturate]
  Q --> CMD
```

### How the skew is made

A systolic array needs row *i* of A to arrive *i* clocks late and column *j*
of B *j* clocks late. Instead of a triangle of shift registers, every row and
column has its **own small RAM bank**, and at step *t* bank *i* is simply read
at address *t - i*. Addresses outside 0..K-1 feed a zero. The result is the
same data pattern with less logic, and K can be anything up to 256.

```
 step t:   0     1     2     3     4   ...
 row 0:  A00   A01   A02   A03    0
 row 1:   0    A10   A11   A12   A13
 row 2:   0     0    A20   A21   A22  ...
```

### The PE

```
            b (from above)
              |
   a  --> [ acc += a*b ] --> a (to the right)       one int8 x int8 multiply per PE
              |                                      32-bit accumulator stays in place
            b (to below)                             ("output stationary")
```

### Protocol

| Cmd | Name | Payload | Reply |
|---|---|---|---|
| `0x10` | SET_K | K-1 | ACK |
| `0x11` | SET_Q | shift[4:0], relu[7] | ACK |
| `0x20` | LOAD_A | N*K bytes, row-major | ACK |
| `0x21` | LOAD_B | K*N bytes, row-major | ACK |
| `0x30` | RUN | - | ACK when done |
| `0x40` | READ_C32 | - | N*N*4 bytes, little-endian |
| `0x41` | READ_C8 | - | N*N bytes |
| `0x50` | INFO | - | N, KMAX_LOG2, VERSION, cycles (16 bit) |

## How to run

```bash
pip install -r requirements.txt     # cocotb, pytest, numpy, pyserial
sudo apt install ghdl
python3 -m pytest tests -v          # everything (about 10 s)
python3 host/accel_cli.py --emulate selftest   # host library against the Python model
```

### On the DE10-Lite (untested so far)

1. Open `boards/de10lite/de10lite_accel.qpf` in Quartus Prime Lite, compile, program.
2. 3.3 V USB-UART adapter: adapter TX -> Arduino D0, adapter RX -> D1, GND -> GND.
   No adapter? An ESP32 dev board works as one: either hold it in reset (EN to GND) and use
   its RX0/TX0 pins, or flash a small Serial <-> Serial2 bridge sketch. `accel_cli.py` keeps
   DTR/RTS low and waits `--settle` seconds after opening the port, so an ESP32 bridge that
   reboots on connect does not corrupt the first reply.
3. `python3 host/accel_cli.py --port COM5 info` then `... selftest --runs 20`.
4. HEX3..0 shows the cycle count of the last run (e.g. `0108` = 264 for K = 256).

```python
from protocol import Accelerator
import serial, numpy as np
acc = Accelerator(serial.Serial("COM5", 115200, timeout=2))
c = acc.matmul(np.random.randint(-128, 128, (10, 300), dtype=np.int8),
               np.random.randint(-128, 128, (300, 7), dtype=np.int8))   # tiled automatically
```

## Repository layout

```
rtl/        pe, systolic_array, sdp_ram, accel_core, uart_cmd, accel_top, uart_tx/rx
host/       protocol.py (host library)  emulator.py (Python device model)  accel_cli.py
tests/      test_core.py  test_system.py (cocotb)   test_host.py (pytest)
boards/de10lite/   top level + Quartus project
```

## How to extend this (step by step)

1. **Get it on the board** and fill in the table: LEs, embedded multipliers, M9K
   blocks, Fmax. Try `N => 8` (64 multipliers; the 10M50 has 144).
2. **Measure the real bottleneck.** Time `selftest` on the board, then compute how
   much of it is UART. Raise the baud rate (921600 works with many adapters) and
   re-measure.
3. **Run a neural network.** The `hls4ml-tutorial` project exports an integer-only
   MLP for handwritten digits. Run each layer as `acc.matmul(...)` + requantise
   and compare accuracy with the Python version. (The `tinyml-int8-engine` repo
   uses the same quantisation scheme.)
4. **Double buffering:** load the next A/B tile while the array runs the current one.
5. **Faster link:** replace the UART with SPI from the Arduino Uno Q or ESP32
   (reuse `spi` cores from `vhdl-serial-ip`, as a slave), or use the JTAG UART.
6. **Port to Verilog/SystemVerilog** and verify with the same cocotb tests and
   Verilator: cocotb tests are simulator- and language-independent.

## Roadmap

- [ ] Quartus compile: resources + Fmax for N = 4 and N = 8
- [ ] Board bring-up with the host self-test
- [ ] MLP inference demo (digits) with accuracy vs Python
- [ ] Double-buffered operand banks
- [ ] SPI host link from the Arduino Uno Q

## License

MIT, see [LICENSE](LICENSE).
