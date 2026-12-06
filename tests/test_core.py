"""cocotb tests of accel_core: operands written straight into the banks."""
import os
import pathlib
import sys

import numpy as np
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ReadOnly, Timer

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "host"))
from protocol import requantize  # noqa: E402

N = int(os.environ.get("ACC_N", "4"))


async def setup(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.rst.value = 1
    for sig in (dut.a_we, dut.b_we, dut.start, dut.relu):
        sig.value = 0
    dut.a_row.value = dut.b_col.value = dut.rd_i.value = dut.rd_j.value = 0
    dut.ld_addr.value = dut.ld_data.value = dut.shift.value = 0
    dut.k_len.value = N
    for _ in range(3):
        await RisingEdge(dut.clk)
    dut.rst.value = 0


async def load(dut, a, b):
    k = a.shape[1]
    dut.k_len.value = k
    for i in range(N):
        for kk in range(k):
            dut.a_we.value, dut.a_row.value = 1, i
            dut.ld_addr.value, dut.ld_data.value = kk, int(a[i, kk]) & 0xFF
            await RisingEdge(dut.clk)
    dut.a_we.value = 0
    for kk in range(k):
        for j in range(N):
            dut.b_we.value, dut.b_col.value = 1, j
            dut.ld_addr.value, dut.ld_data.value = kk, int(b[kk, j]) & 0xFF
            await RisingEdge(dut.clk)
    dut.b_we.value = 0


async def run(dut):
    dut.start.value = 1
    await RisingEdge(dut.clk)
    dut.start.value = 0
    while True:
        await RisingEdge(dut.clk)
        await ReadOnly()
        if dut.done.value == 1:
            break
    await RisingEdge(dut.clk)
    return int(dut.cycles.value)


async def read_c(dut, shift=0, relu=0):
    dut.shift.value, dut.relu.value = shift, relu
    c32 = np.zeros((N, N), np.int64)
    c8 = np.zeros((N, N), np.int64)
    for i in range(N):
        for j in range(N):
            dut.rd_i.value, dut.rd_j.value = i, j
            await Timer(1, unit="ns")
            c32[i, j] = dut.c32.value.to_signed()
            c8[i, j] = dut.c8.value.to_signed()
    return c32, c8


@cocotb.test()
async def random_shapes(dut):
    """Random int8 matrices for many K, including K = 1 and K = 256."""
    await setup(dut)
    rng = np.random.default_rng(7)
    for k in (1, 2, 3, N, 7, 16, 100, 255, 256):
        a = rng.integers(-128, 128, (N, k), dtype=np.int8)
        b = rng.integers(-128, 128, (k, N), dtype=np.int8)
        await load(dut, a, b)
        cyc = await run(dut)
        c32, _ = await read_c(dut)
        exp = a.astype(np.int64) @ b.astype(np.int64)
        assert np.array_equal(c32, exp), f"K={k}: wrong result\n{c32}\n{exp}"
        assert cyc == k + 2 * N, f"K={k}: {cyc} cycles, expected {k + 2 * N}"
    dut._log.info("all K pass; cycles = K + 2N (e.g. K=256 -> %d)", 256 + 2 * N)


@cocotb.test()
async def worst_case_accumulation(dut):
    """-128 * -128 summed 256 times = 4 194 304: no overflow in the accumulators."""
    await setup(dut)
    a = np.full((N, 256), -128, np.int8)
    b = np.full((256, N), -128, np.int8)
    await load(dut, a, b)
    await run(dut)
    c32, _ = await read_c(dut)
    assert (c32 == 256 * 128 * 128).all()


@cocotb.test()
async def requantisation(dut):
    """int8 output stage: rounding shift, ReLU, saturation, for several settings."""
    await setup(dut)
    rng = np.random.default_rng(11)
    k = 32
    a = rng.integers(-128, 128, (N, k), dtype=np.int8)
    b = rng.integers(-128, 128, (k, N), dtype=np.int8)
    await load(dut, a, b)
    await run(dut)
    exp32 = a.astype(np.int64) @ b.astype(np.int64)
    for shift, relu in ((0, 0), (8, 0), (10, 1), (12, 0), (15, 1), (31, 0)):
        _, c8 = await read_c(dut, shift, relu)
        assert np.array_equal(c8, requantize(exp32, shift, relu)), f"shift={shift} relu={relu}"


@cocotb.test()
async def back_to_back_runs_reuse_operands(dut):
    """RUN twice without reloading: same answer (accumulators are cleared)."""
    await setup(dut)
    rng = np.random.default_rng(3)
    a = rng.integers(-128, 128, (N, 9), dtype=np.int8)
    b = rng.integers(-128, 128, (9, N), dtype=np.int8)
    await load(dut, a, b)
    await run(dut)
    first, _ = await read_c(dut)
    await run(dut)
    second, _ = await read_c(dut)
    assert np.array_equal(first, second)


def _run(n):
    from cocotb_tools.runner import get_runner
    b = ROOT / f"sim_build_core_n{n}"
    srcs = [ROOT / "rtl" / f for f in ("accel_pkg.vhd", "pe.vhd", "systolic_array.vhd",
                                       "sdp_ram.vhd", "accel_core.vhd")]
    runner = get_runner(os.getenv("SIM", "ghdl"))
    runner.build(sources=srcs, hdl_toplevel="accel_core", build_args=["--std=08"],
                 always=True, build_dir=b)
    runner.test(hdl_toplevel="accel_core", test_module="test_core",
                test_dir=pathlib.Path(__file__).parent, build_dir=b,
                parameters={"N": n, "KMAX_LOG2": 8}, extra_env={"ACC_N": str(n)},
                test_args=["--std=08", f"--workdir={b}"])


def test_core_4x4():
    _run(4)


def test_core_8x8():
    _run(8)


def test_core_1x1():
    _run(1)
