#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""Standalone Python peer for the Elixir binding tests.

Runs in its own operating system process and uses the *official* Python
binding from ``py/lingofuse`` (not a hand written ctypes shim), so a passing
test proves that the two bindings agree on the wire format rather than only
that both can talk to themselves.

It publishes application "py_peer" with the same three APIs the Elixir peer
offers, so the Elixir client code is identical against either language.

Usage:
    python py_peer.py <address> <ready_file> <seconds>
"""

import sys
import os
import time

HERE = os.path.dirname(os.path.abspath(__file__))
# The binding normally lives next to this repository tree. The path stays
# relative so the checkout can be copied anywhere, and LINGOFUSE_PY_ROOT wins
# when the copy does not keep the original layout.
_CANDIDATE_ROOTS = [
    os.environ.get("LINGOFUSE_PY_ROOT", ""),
    os.path.join(HERE, "..", "..", "..", "py"),
    os.path.join(HERE, "..", "..", "py"),
]

for _root in _CANDIDATE_ROOTS:
    if _root and os.path.isdir(os.path.join(_root, "lingofuse")):
        sys.path.insert(0, _root)
        break
else:
    sys.stderr.write(
        "py_peer: cannot find the Python binding (py/lingofuse).\n"
        "        Put it three levels above this script, next to it, or set\n"
        "        LINGOFUSE_PY_ROOT to the directory that contains lingofuse/.\n"
    )
    raise SystemExit(3)

from lingofuse import _lf_native                      # noqa: E402
from lingofuse.core import App                        # noqa: E402


def add_callback(trigger, inp, out):
    a = inp.read_int32()
    b = inp.read_int32()
    # struct.pack rejects out of range values, so wrap to int32 explicitly -
    # the same 32 bit overflow the Elixir and Pascal peers exhibit.
    total = (a + b) & 0xFFFFFFFF
    if total >= 0x80000000:
        total -= 0x100000000
    print("[py-peer] add(%d, %d)" % (a, b), flush=True)
    out.write_int32(total)


def inv_seri_callback(trigger, inp, out):
    b = inp.read_uint8()
    w = inp.read_uint16()
    c = inp.read_uint32()
    u64 = inp.read_uint64()
    s = inp.read_string()
    f = inp.read_single()

    out.write_single(f)
    out.write_string(s)
    out.write_uint64(u64)
    out.write_uint32(c)
    out.write_uint16(w)
    out.write_uint8(b)
    print("[py-peer] inv_seri echo", flush=True)


def json_echo_callback(trigger, inp, out):
    obj = inp.read_json()
    # Round trip the document and add a marker so the caller can prove that
    # the answer came from this process.
    obj = dict(obj)
    obj["peer"] = "python"
    out.write_json(obj)
    print("[py-peer] json_echo %r" % (obj,), flush=True)


def main():
    if len(sys.argv) < 4:
        print("usage: py_peer.py <address> <ready_file> <seconds>")
        return 2

    address = sys.argv[1].encode()
    ready_file = sys.argv[2]
    seconds = float(sys.argv[3])

    app = App("py_peer", "Python peer for the Elixir interop tests")
    app.register_call("add", add_callback, "int32 add(int32 a, int32 b)")
    app.register_call("inv_seri", inv_seri_callback, "mixed type echo")
    app.register_call("json_echo", json_echo_callback, "JSON echo with a peer marker")

    _lf_native.LF_SetOption(b"Wait_Connection_ReadyOk", b"False")
    _lf_native.LF_ResetPrepare()
    _lf_native.LF_PrepareService(address, address)
    _lf_native.LF_PrepareClient(address, app.raw)
    if _lf_native.LF_PrepareDone() != 1:
        print("[py-peer] prepare_done failed", flush=True)
        return 1

    with open(ready_file, "w", encoding="ascii") as handle:
        handle.write("ready")
    print("[py-peer] ready on %s" % address.decode(), flush=True)

    time.sleep(seconds)
    print("[py-peer] stopping", flush=True)
    _lf_native.LF_ExitMainThread()
    _lf_native.LF_Shutdown()
    return 0


if __name__ == "__main__":
    sys.exit(main())
