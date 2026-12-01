#!/usr/bin/env python3
"""Regenerate the test fixtures in Tests/NpyCoreTests/Fixtures (needs numpy)."""
import os
import sys

import numpy as np

out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
    os.path.dirname(__file__), "..", "Tests", "NpyCoreTests", "Fixtures")
os.makedirs(out, exist_ok=True)


def p(name):
    return os.path.join(out, name)


np.save(p("f32_2d.npy"), np.arange(12, dtype=np.float32).reshape(3, 4))
np.save(p("i64_1d.npy"), np.array([-3, 0, 7, 2**40], dtype=np.int64))
np.save(p("u8_img.npy"), (np.arange(16 * 24 * 3) % 256).astype(np.uint8).reshape(16, 24, 3))
np.save(p("bool.npy"), np.array([True, False, True]))
np.save(p("f16.npy"), np.array([1.5, -2.0, 0.25], dtype=np.float16))
np.save(p("c64.npy"), np.array([1 + 2j, -3.5j], dtype=np.complex64))
np.save(p("fortran.npy"), np.asfortranarray(np.arange(6, dtype=np.int32).reshape(2, 3)))
np.save(p("be_f8.npy"), np.array([1.25, -7.5], dtype=">f8"))
np.save(p("unicode.npy"), np.array(["ab", "héllo"], dtype="<U5"))
np.save(p("bytes.npy"), np.array([b"xy", b"abc"], dtype="S3"))
np.save(p("scalar.npy"), np.array(3.5))
np.save(p("empty.npy"), np.zeros((0,), dtype=np.float64))
np.save(p("structured.npy"), np.array([(1, 2.0)], dtype=[("a", "<i4"), ("b", "<f8")]))
np.save(p("object.npy"), np.array([{"k": 1}, None], dtype=object), allow_pickle=True)
with open(p("v2.npy"), "wb") as f:
    np.lib.format.write_array(f, np.array([1, 2, 3], dtype=np.int16), version=(2, 0))

# Image stacks: (N, H, W) and (N, H, W, C)
np.save(p("stack_gray.npy"), (np.arange(8 * 64 * 192) % 251).astype(np.uint8).reshape(8, 64, 192))
np.save(p("stack_rgb.npy"), (np.arange(5 * 32 * 32 * 3) % 256).astype(np.uint8).reshape(5, 32, 32, 3))
np.save(p("stack_many.npy"), np.zeros((20, 16, 16), dtype=np.uint8))
# float stack: frame 0 all 0.0, frame 1 all 4.0 -> one shared range, so frame 0 black, frame 1 white
np.save(p("stack_float.npy"), np.stack([np.zeros((16, 16)), np.full((16, 16), 4.0)]).astype(np.float32))

np.savez(p("stored.npz"), a=np.arange(5, dtype=np.int32), b=np.eye(2))
np.savez_compressed(p("compressed.npz"), x=np.linspace(0, 1, 1000), y=np.array([[1, 2], [3, 4]], dtype=np.uint16))
print("fixtures written to", os.path.abspath(out))

# ZIP64 local headers (what numpy itself writes for very large members)
import zipfile
with zipfile.ZipFile(p("zip64.npz"), "w", zipfile.ZIP_DEFLATED) as z:
    with z.open("big.npy", "w", force_zip64=True) as f:
        np.lib.format.write_array(f, np.arange(10, dtype=np.float64))
