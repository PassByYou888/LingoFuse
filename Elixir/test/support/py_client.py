#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""Python client for the Elixir service interop test.

The mirror image of ``py_peer.py``: here Python is the *caller* and the Elixir
side hosts the application, which proves the direction that matters most for
a service written in Elixir.

It calls three APIs on application ``elixir_service_node``:

    add        int32 + int32        -> int32
    inv_seri   six mixed types      -> echoed in reverse
    json_echo  any JSON document    -> the document plus a marker

The outcomes are written to a JSON file so the Elixir test can assert on them
without parsing console output.

Usage:
    python py_client.py <address> <result_file>
"""

import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
# Same lookup rule as py_peer.py: relative to this script, overridable with
# LINGOFUSE_PY_ROOT, so a copied checkout still finds the binding.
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
        "py_client: cannot find the Python binding (py/lingofuse).\n"
        "          Put it three levels above this script, next to it, or set\n"
        "          LINGOFUSE_PY_ROOT to the directory that contains lingofuse/.\n"
    )
    raise SystemExit(3)

from lingofuse import _lf_native                      # noqa: E402
from lingofuse.core import DataHandle                 # noqa: E402

APP = b"elixir_service_node"


def call(api, fill):
    """Builds a request handle, calls the Elixir service, returns the bytes."""
    with DataHandle(api) as send:
        fill(send)
        result = _lf_native.LF_Call(APP, send.raw, 5000)
        if not result:
            return None
        size = _lf_native.LF_GetSize(result)
        if size == 0:
            _lf_native.LF_FreeData(result)
            return None
        with DataHandle._from_raw(result, owned=True) as received:
            return received.read_all_bytes()


def add(a, b):
    def fill(send):
        send.write_int32(a)
        send.write_int32(b)

    raw = call("add", fill)
    if raw is None:
        return None
    # read_all_bytes is raw; decode the two's complement int32 ourselves.
    return int.from_bytes(raw[:4], "little", signed=True)


def inv_seri():
    def fill(send):
        send.write_uint8(200)
        send.write_uint16(0x10)
        send.write_uint32(0x2F)
        send.write_uint64(0x3F)
        send.write_string("hello world")
        send.write_single(3.14)

    raw = call("inv_seri", fill)
    if raw is None:
        return None

    single = int.from_bytes(raw[0:4], "little")
    text_end = raw.index(b"\x00", 4)
    text = raw[4:text_end].decode("utf-8")
    offset = text_end + 1
    uint64 = int.from_bytes(raw[offset:offset + 8], "little")
    offset += 8
    uint32 = int.from_bytes(raw[offset:offset + 4], "little")
    offset += 4
    uint16 = int.from_bytes(raw[offset:offset + 2], "little")
    offset += 2
    uint8 = raw[offset]

    import struct
    return {
        "single": struct.unpack("<f", struct.pack("<I", single))[0],
        "string": text,
        "uint64": uint64,
        "uint32": uint32,
        "uint16": uint16,
        "uint8": uint8,
    }


def json_echo():
    def fill(send):
        send.write_json({"a": 1, "text": "中文<>"})

    raw = call("json_echo", fill)
    if raw is None:
        return None
    if raw.endswith(b"\x00"):
        raw = raw[:-1]
    return json.loads(raw.decode("utf-8"))


def main():
    if len(sys.argv) < 3:
        print("usage: py_client.py <address> <result_file>")
        return 2

    address = sys.argv[1].encode()
    result_file = sys.argv[2]

    _lf_native.LF_ResetPrepare()
    _lf_native.LF_PrepareClient(address, None)
    if _lf_native.LF_PrepareDone() != 1:
        print("[py-client] prepare_done failed", flush=True)
        return 1

    # The service announces itself periodically; retry until the first call
    # succeeds instead of guessing a fixed delay.
    deadline = time.time() + 30.0
    outcome = None
    while time.time() < deadline:
        outcome = add(5, 7)
        if outcome is not None:
            break
        time.sleep(0.3)

    report = {"add": outcome}

    if outcome is not None:
        report["inv_seri"] = inv_seri()
        report["json_echo"] = json_echo()

    with open(result_file, "w", encoding="utf-8") as handle:
        json.dump(report, handle, ensure_ascii=False)

    print("[py-client] report: %r" % (report,), flush=True)

    _lf_native.LF_ExitMainThread()
    _lf_native.LF_Shutdown()
    return 0 if report.get("add") is not None else 1


if __name__ == "__main__":
    sys.exit(main())
