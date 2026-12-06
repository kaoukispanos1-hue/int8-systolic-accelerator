"""End-to-end cocotb test: bytes over the UART pins of accel_top.

The UART runs at CLK_HZ / 8 (8 clocks per bit) so the simulation is fast;
on the board the same RTL runs at 115200 baud from 50 MHz.
"""
import os
import pathlib
import sys

import numpy as np
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer, with_timeout

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "host"))
from protocol import (ACK, NAK, SET_K, SET_Q, LOAD_A, LOAD_B, RUN, READ_C32,  # noqa: E402
                      READ_C8, INFO, requantize)

N = 4
CLK_NS = 100
BIT_NS = 8 * CLK_NS


class UartBfm:
    def __init__(self, dut):
        self.dut = dut
        dut.uart_rx.value = 1

    async def send(self, data):
        for byte in bytes(data):
            self.dut.uart_rx.value = 0
            await Timer(BIT_NS, unit="ns")
            for i in range(8):
                self.dut.uart_rx.value = (byte >> i) & 1
                await Timer(BIT_NS, unit="ns")
            self.dut.uart_rx.value = 1
            await Timer(BIT_NS, unit="ns")

    async def recv(self, n, timeout_us=20000):
        out = bytearray()
        for _ in range(n):
            await with_timeout(FallingEdge(self.dut.uart_tx), timeout_us, "us")
            await Timer(BIT_NS * 1.5, unit="ns")
            v = 0
            for i in range(8):
                v |= int(self.dut.uart_tx.value) << i
                await Timer(BIT_NS, unit="ns")
            assert self.dut.uart_tx.value == 1, "stop bit missing"
            out.append(v)
        return bytes(out)

    async def cmd(self, c, payload=b""):
        await self.send(bytes([c]) + bytes(payload))
        r = (await self.recv(1))[0]
        assert r == ACK, f"cmd 0x{c:02x} got 0x{r:02x}"


async def setup(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    bfm = UartBfm(dut)
    dut.rst.value = 1
    for _ in range(5):
        await RisingEdge(dut.clk)
    dut.rst.value = 0
    await Timer(BIT_NS, unit="ns")
    return bfm


@cocotb.test()
async def info_and_nak(dut):
    bfm = await setup(dut)
    await bfm.send([INFO])
    n, klog, ver, lo, hi = await bfm.recv(5)
    assert (n, klog, ver) == (N, 8, 1)
    await bfm.send([0x77])
    assert (await bfm.recv(1))[0] == NAK


@cocotb.test()
async def matmul_over_uart(dut):
    """Load, run and read back three random problems through the UART pins."""
    bfm = await setup(dut)
    rng = np.random.default_rng(5)
    for k in (1, 6, 20):
        a = rng.integers(-128, 128, (N, k), dtype=np.int8)
        b = rng.integers(-128, 128, (k, N), dtype=np.int8)
        await bfm.cmd(SET_K, [k - 1])
        await bfm.cmd(LOAD_A, a.tobytes())
        await bfm.cmd(LOAD_B, b.tobytes())
        await bfm.cmd(RUN)
        await bfm.send([READ_C32])
        c = np.frombuffer(await bfm.recv(N * N * 4), dtype="<i4").reshape(N, N)
        exp = a.astype(np.int32) @ b.astype(np.int32)
        assert np.array_equal(c, exp), f"K={k}\n{c}\n{exp}"
        await bfm.cmd(SET_Q, [7 | 0x80])
        await bfm.send([READ_C8])
        c8 = np.frombuffer(await bfm.recv(N * N), dtype=np.int8).reshape(N, N)
        assert np.array_equal(c8, requantize(exp, 7, True))
        await bfm.send([INFO])
        info = await bfm.recv(5)
        assert info[3] | info[4] << 8 == k + 2 * N
    dut._log.info("3 matmuls over UART match numpy (int32 and int8 outputs)")


def test_system():
    from cocotb_tools.runner import get_runner
    b = ROOT / "sim_build_system"
    srcs = [ROOT / "rtl" / f for f in ("accel_pkg.vhd", "pe.vhd", "systolic_array.vhd", "sdp_ram.vhd",
                                       "accel_core.vhd", "uart_tx.vhd", "uart_rx.vhd",
                                       "uart_cmd.vhd", "accel_top.vhd")]
    runner = get_runner(os.getenv("SIM", "ghdl"))
    runner.build(sources=srcs, hdl_toplevel="accel_top", build_args=["--std=08"],
                 always=True, build_dir=b)
    runner.test(hdl_toplevel="accel_top", test_module="test_system",
                test_dir=pathlib.Path(__file__).parent, build_dir=b,
                parameters={"N": N, "KMAX_LOG2": 8, "CLK_HZ": 8_000, "BAUD": 1_000},
                test_args=["--std=08", f"--workdir={b}"])
