"""Host side of the accelerator's UART protocol (see rtl/uart_cmd.vhd).

Transport-agnostic: anything with write(bytes) and read(n) -> bytes works,
e.g. a pyserial Serial object, or the Python device model in emulator.py.
"""
import numpy as np

ACK, NAK = 0x06, 0x15
SET_K, SET_Q, LOAD_A, LOAD_B, RUN, READ_C32, READ_C8, INFO = \
    0x10, 0x11, 0x20, 0x21, 0x30, 0x40, 0x41, 0x50


class ProtocolError(RuntimeError):
    pass


def requantize(acc, shift, relu):
    """Bit-exact model of the int8 output stage in accel_core.vhd."""
    v = np.asarray(acc, dtype=np.int64)
    if shift > 0:
        v = (v + (1 << (shift - 1))) >> shift
    if relu:
        v = np.maximum(v, 0)
    return np.clip(v, -128, 127).astype(np.int8)


class Accelerator:
    def __init__(self, port):
        self.port = port
        info = self.info()
        self.n, self.kmax = info["N"], 1 << info["KMAX_LOG2"]

    # ------------------------------------------------------------- low level
    def _read(self, n):
        data = self.port.read(n)
        if len(data) != n:
            raise ProtocolError(f"expected {n} bytes, got {len(data)} (timeout?)")
        return data

    def _cmd(self, cmd, payload=b""):
        self.port.write(bytes([cmd]) + bytes(payload))
        r = self._read(1)[0]
        if r != ACK:
            raise ProtocolError(f"command 0x{cmd:02x}: reply 0x{r:02x}")

    def info(self):
        self.port.write(bytes([INFO]))
        n, klog, ver, lo, hi = self._read(5)
        return {"N": n, "KMAX_LOG2": klog, "VERSION": ver, "cycles": lo | hi << 8}

    # ------------------------------------------------------------ one tile
    def matmul_tile(self, a, b, shift=None, relu=False):
        """C = A (N x K) @ B (K x N) on the FPGA. int32 result, or int8 if shift given."""
        a = np.asarray(a, dtype=np.int8)
        b = np.asarray(b, dtype=np.int8)
        n, k = a.shape
        if n != self.n or b.shape != (k, self.n) or not 1 <= k <= self.kmax:
            raise ValueError(f"need A {self.n}xK and B Kx{self.n} with 1 <= K <= {self.kmax}")
        self._cmd(SET_K, [k - 1])
        self._cmd(LOAD_A, a.tobytes())                 # row-major
        self._cmd(LOAD_B, b.tobytes())
        if shift is not None:
            self._cmd(SET_Q, [(shift & 0x1F) | (0x80 if relu else 0)])
        self._cmd(RUN)
        if shift is None:
            self.port.write(bytes([READ_C32]))
            raw = self._read(self.n * self.n * 4)
            return np.frombuffer(raw, dtype="<i4").reshape(self.n, self.n).copy()
        self.port.write(bytes([READ_C8]))
        raw = self._read(self.n * self.n)
        return np.frombuffer(raw, dtype=np.int8).reshape(self.n, self.n).copy()

    # ------------------------------------------------ any size, by tiling
    def matmul(self, a, b):
        """int32 C = A (M x K) @ B (K x P) for any M, K, P using N x N output tiles."""
        a = np.asarray(a, dtype=np.int8)
        b = np.asarray(b, dtype=np.int8)
        m, k = a.shape
        k2, p = b.shape
        assert k == k2
        n = self.n
        c = np.zeros((m, p), dtype=np.int64)
        for i0 in range(0, m, n):
            for j0 in range(0, p, n):
                for k0 in range(0, k, self.kmax):
                    kk = min(self.kmax, k - k0)
                    at = np.zeros((n, kk), np.int8)
                    bt = np.zeros((kk, n), np.int8)
                    blk_a = a[i0:i0 + n, k0:k0 + kk]
                    blk_b = b[k0:k0 + kk, j0:j0 + n]
                    at[:blk_a.shape[0]] = blk_a
                    bt[:, :blk_b.shape[1]] = blk_b
                    t = self.matmul_tile(at, bt)
                    c[i0:i0 + n, j0:j0 + n] += t[:min(n, m - i0), :min(n, p - j0)]
        return c.astype(np.int32)
