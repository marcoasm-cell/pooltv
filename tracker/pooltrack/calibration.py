"""Table calibration: the 4 corners of the playing surface -> homography from pixels to cm.

In production the corners are clicked by hand once per table. find_corners() detects
the cloth by colour and is a starting point (it works well on the blue cloth).
"""
import json

import cv2
import numpy as np

from .detector import cloth_mask

DEFAULT_TABLE_CM = (112.0, 224.0)  # playing area, width x length, long side vertical as on camera
PX_PER_CM = 4  # resolution of the rectified (top-down) image used for debugging


def find_corners(frame, roi):
    """Corners (TL, TR, BR, BL, in frame pixels) of the cloth inside roi = (x0, y0, x1, y1)."""
    x0, y0, x1, y1 = roi
    m = cloth_mask(cv2.cvtColor(frame[y0:y1, x0:x1], cv2.COLOR_BGR2HSV))
    m = cv2.morphologyEx(m, cv2.MORPH_CLOSE, np.ones((25, 25), np.uint8))
    cnts, _ = cv2.findContours(m, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    if not cnts:
        raise ValueError("no cloth found in the region")
    hull = cv2.convexHull(max(cnts, key=cv2.contourArea))
    eps = 0.01 * cv2.arcLength(hull, True)
    approx = cv2.approxPolyDP(hull, eps, True)
    while len(approx) > 4:
        eps *= 1.2
        approx = cv2.approxPolyDP(hull, eps, True)
    if len(approx) != 4:
        raise ValueError("could not fit 4 corners; pass them by hand")
    return order_corners(approx.reshape(-1, 2).astype(np.float32) + [x0, y0])


def order_corners(pts):
    pts = np.asarray(pts, np.float32)
    s, d = pts.sum(1), np.diff(pts, axis=1).ravel()
    return np.array([pts[s.argmin()], pts[d.argmin()], pts[s.argmax()], pts[d.argmax()]], np.float32)


def make_calibration(corners, roi, table_cm=DEFAULT_TABLE_CM):
    corners = order_corners(corners)
    w, h = table_cm
    dst = np.float32([[0, 0], [w, 0], [w, h], [0, h]]) * PX_PER_CM
    H = cv2.getPerspectiveTransform(corners, dst)
    return {"roi": [int(v) for v in roi], "corners": corners.tolist(), "H": H.tolist(),
            "table_cm": [float(w), float(h)], "px_per_cm": PX_PER_CM}


def roi_around(corners, frame_shape, margin=40):
    """A region that contains the table plus a margin (arms reaching in are still inside)."""
    c = np.asarray(corners)
    hgt, wid = frame_shape[:2]
    x0, y0 = np.maximum(c.min(0) - margin, 0).astype(int)
    x1, y1 = np.minimum(c.max(0) + margin, [wid, hgt]).astype(int)
    return int(x0), int(y0), int(x1), int(y1)


def oriented(corners, length_width=(224.0, 112.0)):
    """table_cm (width, height in the image) for these corners: the long side of the table
    goes where the long side of the quadrilateral is."""
    c = order_corners(corners)
    across = (np.hypot(*(c[1] - c[0])) + np.hypot(*(c[2] - c[3]))) / 2
    down = (np.hypot(*(c[3] - c[0])) + np.hypot(*(c[2] - c[1]))) / 2
    length, width = max(length_width), min(length_width)
    return (width, length) if down >= across else (length, width)


def from_normalized(corners, size, length_width=(224.0, 112.0)):
    """Calibration for frames of size (w, h), from corners given as fractions of the frame
    (0..1), as PoolTV stores them: the same table works for the 360p and the 720p video."""
    w, h = size
    px = np.float32(corners) * [w, h]
    return make_calibration(px, roi_around(px, (h, w)), oriented(px, length_width))


def to_normalized(corners, size):
    w, h = size
    return [[round(float(x) / w, 5), round(float(y) / h, 5)] for x, y in order_corners(corners)]


def load(path):
    with open(path) as f:
        return json.load(f)


def save(calib, path):
    with open(path, "w") as f:
        json.dump(calib, f, indent=1)
