"""A byte-level Python model of the FPGA (same protocol, same arithmetic).

Lets the host library be tested without hardware, and documents what the
RTL is expected to do.
"""
import numpy as np

from protocol import ACK, NAK, SET_K, SET_Q, LOAD_A, LOAD_B, RUN, READ_C32, READ_C8, INFO, requantize


class Emulator:
    def __init__(self, n=4, kmax_log2=8):
        self.n, self.kmax_log2 = n, kmax_log2
        self.k = n
        self.shift, self.relu = 0, False
        self.a = np.zeros((n, 1 << kmax_log2), np.int8)
        self.b = np.zeros((1 << kmax_log2, n), np.int8)
        self.c = np.zeros((n, n), np.int64)
        self.cycles = 0
        self.inbuf = bytearray()
        self.outbuf = bytearray()

    def write(self, data):
        self.inbuf += data
        self._process()

    def read(self, n):
        out, self.outbuf = bytes(self.outbuf[:n]), self.outbuf[n:]
        return out

    def _process(self):
        n = self.n
        while self.inbuf:
            cmd = self.inbuf[0]
            need = {SET_K: 2, SET_Q: 2, LOAD_A: 1 + n * self.k, LOAD_B: 1 + n * self.k}.get(cmd, 1)
            if len(self.inbuf) < need:
                return
            body, self.inbuf = self.inbuf[1:need], self.inbuf[need:]
            if cmd == SET_K:
                self.k = body[0] + 1
                self.outbuf.append(ACK)
            elif cmd == SET_Q:
                self.shift, self.relu = body[0] & 0x1F, bool(body[0] & 0x80)
                self.outbuf.append(ACK)
            elif cmd == LOAD_A:
                self.a[:, :self.k] = np.frombuffer(bytes(body), np.int8).reshape(n, self.k)
                self.outbuf.append(ACK)
            elif cmd == LOAD_B:
                self.b[:self.k, :] = np.frombuffer(bytes(body), np.int8).reshape(self.k, n)
                self.outbuf.append(ACK)
            elif cmd == RUN:
                self.c = self.a[:, :self.k].astype(np.int64) @ self.b[:self.k].astype(np.int64)
                self.cycles = self.k + 2 * n - 2 + 2      # array steps + clear + flush
                self.outbuf.append(ACK)
            elif cmd == READ_C32:
                self.outbuf += self.c.astype("<i4").tobytes()
            elif cmd == READ_C8:
                self.outbuf += requantize(self.c, self.shift, self.relu).tobytes()
            elif cmd == INFO:
                self.outbuf += bytes([n, self.kmax_log2, 1, self.cycles & 0xFF, self.cycles >> 8])
            else:
                self.outbuf.append(NAK)
