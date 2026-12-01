#!/usr/bin/env python3
"""Write docs/demo.npz, the synthetic file used for the README screenshot (needs numpy)."""
import os

import numpy as np

out = os.path.join(os.path.dirname(__file__), "..", "docs", "demo.npz")
rng = np.random.default_rng(7)

# 96x128 RGB test card: hue gradient with a few rings
h, w = 96, 128
y, x = np.mgrid[0:h, 0:w]
r = np.hypot(x - w / 2, y - h / 2)
image = np.stack([
    (255 * x / w),
    (255 * y / h),
    (127 + 127 * np.sin(r / 4)),
], axis=-1).astype(np.uint8)

np.savez_compressed(
    out,
    image=image,
    keypoints=rng.normal(0, 1, (68, 2)).astype(np.float32),
    scores=np.array([0.91, 0.05, 0.03, 0.01], dtype=np.float32),
    label=np.int32(3),
)
print("wrote", os.path.abspath(out))
