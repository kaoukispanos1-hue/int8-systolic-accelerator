#!/usr/bin/env python3
"""Talk to the accelerator on the DE10-Lite over a USB-UART adapter.

    pip install pyserial numpy
    python3 host/accel_cli.py --port /dev/ttyUSB0 info
    python3 host/accel_cli.py --port COM5 selftest --runs 20
    python3 host/accel_cli.py --emulate selftest       # no hardware: Python model

Works with any USB-UART adapter, including an ESP32 board used as a bridge
(see the README).
"""
import argparse
import time

import numpy as np

from protocol import Accelerator


def open_port(args):
    if args.emulate:
        from emulator import Emulator
        return Emulator()
    import serial                                    # pyserial
    port = serial.Serial(baudrate=args.baud, timeout=2)
    port.port = args.port
    port.dtr = port.rts = False      # do not pulse DTR/RTS: that resets an ESP32 used as the bridge
    port.open()
    time.sleep(args.settle)          # let a board that did reset finish booting...
    port.reset_input_buffer()        # ...and drop its boot messages
    return port


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--port", default="/dev/ttyUSB0")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--settle", type=float, default=1.0,
                    help="seconds to wait after opening the port (default 1.0)")
    ap.add_argument("--emulate", action="store_true", help="use the Python model instead")
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("info")
    st = sub.add_parser("selftest", help="random matmuls checked against numpy")
    st.add_argument("--runs", type=int, default=10)
    st.add_argument("--seed", type=int, default=0)
    args = ap.parse_args()

    acc = Accelerator(open_port(args))
    if args.cmd == "info":
        print(acc.info())
        return
    rng = np.random.default_rng(args.seed)
    ok = 0
    t0 = time.time()
    for r in range(args.runs):
        m, k, p = rng.integers(1, 20), rng.integers(1, 300), rng.integers(1, 20)
        a = rng.integers(-128, 128, (m, k), dtype=np.int8)
        b = rng.integers(-128, 128, (k, p), dtype=np.int8)
        good = np.array_equal(acc.matmul(a, b), a.astype(np.int64) @ b.astype(np.int64))
        ok += good
        print(f"run {r:3d}: {m}x{k} @ {k}x{p}  {'OK' if good else 'MISMATCH'}")
    print(f"{ok}/{args.runs} correct in {time.time() - t0:.1f} s "
          f"(time is dominated by the 115200-baud UART, not the array)")


if __name__ == "__main__":
    main()
