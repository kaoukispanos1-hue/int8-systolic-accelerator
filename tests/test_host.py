"""Host library tests against the Python device model (no simulator needed)."""
import numpy as np
import pytest

from emulator import Emulator
from protocol import Accelerator, ProtocolError, requantize


@pytest.fixture
def acc():
    return Accelerator(Emulator(n=4, kmax_log2=8))


def test_info(acc):
    assert acc.n == 4 and acc.kmax == 256


def test_tile(acc):
    rng = np.random.default_rng(0)
    a = rng.integers(-128, 128, (4, 37), dtype=np.int8)
    b = rng.integers(-128, 128, (37, 4), dtype=np.int8)
    assert np.array_equal(acc.matmul_tile(a, b), a.astype(np.int32) @ b.astype(np.int32))


@pytest.mark.parametrize("m,k,p", [(1, 1, 1), (5, 3, 7), (16, 300, 9), (33, 513, 2)])
def test_tiled_matmul_any_shape(acc, m, k, p):
    rng = np.random.default_rng(m * 1000 + k + p)
    a = rng.integers(-128, 128, (m, k), dtype=np.int8)
    b = rng.integers(-128, 128, (k, p), dtype=np.int8)
    assert np.array_equal(acc.matmul(a, b), a.astype(np.int64) @ b.astype(np.int64))


def test_int8_output(acc):
    rng = np.random.default_rng(1)
    a = rng.integers(-128, 128, (4, 64), dtype=np.int8)
    b = rng.integers(-128, 128, (64, 4), dtype=np.int8)
    exp = requantize(a.astype(np.int64) @ b.astype(np.int64), 10, True)
    assert np.array_equal(acc.matmul_tile(a, b, shift=10, relu=True), exp)


def test_requantize_rules():
    assert requantize([255], 1, False)[0] == 127        # (255+1)>>1 = 128 -> saturates
    assert requantize([-3], 1, False)[0] == -1          # (-3+1)>>1 = -1 (round half up)
    assert requantize([-1000], 2, True)[0] == 0         # ReLU
    assert requantize([-1000], 2, False)[0] == -128     # saturation


def test_bad_command_gets_nak(acc):
    with pytest.raises(ProtocolError):
        acc._cmd(0x99)


def test_shape_checks(acc):
    with pytest.raises(ValueError):
        acc.matmul_tile(np.zeros((3, 4), np.int8), np.zeros((4, 4), np.int8))
