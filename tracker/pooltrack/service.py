"""What the tracker service does for PoolTV, on YouTube videos.

- analyse(): the full trajectories of one shot (720p, every frame), on demand.
- suggest_corners(): the cloth's corners in a frame, to start a calibration.
- scan(): shot start/end over a stretch of a recorded video (light mode), in parallel
  pieces; the shot finder of the test page uses it.
"""
import time
from concurrent.futures import ThreadPoolExecutor

import cv2
import numpy as np

from . import calibration as calib_mod
from . import youtube
from .pipeline import run_frames
from .watch import TableWatcher, calibration_for

ANALYSE_HEIGHT, ANALYSE_FPS = 720, 30
BEFORE_S, AFTER_S = 2.0, 1.5  # read a little around the shot: the cue ball at rest, the last roll
LIGHT_HEIGHT, LIGHT_FPS = 360, 6


def analyse(video_id, start, end, calibration):
    """Balls of the shot between start and end (seconds of the video), as
    {start, end, balls: [{id, cls, cue, points: [[t, x_cm, y_cm]], gaps}], table_cm, ...}.
    start/end may be rough (a live's light mode): the shot found nearest to them is used,
    and its own start/end come back."""
    t0 = time.perf_counter()
    begin = max(0.0, start - BEFORE_S)
    frames = youtube.Frames(video_id, ANALYSE_HEIGHT, ANALYSE_FPS, start=begin, duration=end + AFTER_S - begin)
    with frames:
        calib = calibration_for(calibration, frames.size)
        result = run_frames(frames, calib, ANALYSE_FPS, trajectories=True)

    def overlap(s):
        return min(s["end"], end) - max(s["start"], start)

    best = max(result["shots"], key=overlap, default=None)
    if best is not None and overlap(best) <= -1.0:
        best = None
    return {
        "found": best is not None,
        "start": best["start"] if best else start,
        "end": best["end"] if best else end,
        "balls": best["balls"] if best else [],
        # [[t, [polygon [[x_cm, y_cm], ...], ...]], ...]: what covered a ball, seen from above
        "covers": best.get("covers", []) if best else [],
        "table_cm": result["table_cm"],
        "fps": ANALYSE_FPS,
        "frames": result["frames"],
        "cpu_s": result["cpu_s"],
        "wall_s": round(time.perf_counter() - t0, 2),
    }


def snapshot_jpeg(video_id, at=None):
    ok, buf = cv2.imencode(".jpg", youtube.snapshot(video_id, at), [cv2.IMWRITE_JPEG_QUALITY, 85])
    return buf.tobytes()


def suggest_corners(video_id, at=None, roi=(0.0, 0.0, 1.0, 1.0)):
    """Corners (TL, TR, BR, BL, as fractions of the frame) of the cloth inside roi
    (x0, y0, x1, y1, fractions)."""
    frame = youtube.snapshot(video_id, at)
    h, w = frame.shape[:2]
    box = np.clip(np.array(roi, float), 0, 1) * [w, h, w, h]
    x0, y0, x1, y1 = box.astype(int)
    corners = calib_mod.find_corners(frame, (x0, y0, x1, y1))
    return calib_mod.to_normalized(corners, (w, h))


def scan(video_id, t_from, t_to, tables, on_shot, on_progress=None, piece_s=60.0, overlap_s=8.0, workers=4):
    """Shots of each table between t_from and t_to (seconds of a recorded video).

    tables: [{pool_table_id, calibration}]. The stretch is cut in pieces read in parallel;
    each piece is read with overlap_s more on both sides (the tracking needs to settle),
    and keeps the shots that start inside it. on_shot(pool_table_id, shot) is called as
    shots are found; on_progress(done_pieces, pieces)."""
    bounds = list(np.arange(t_from, t_to, piece_s)) + [t_to]
    pieces = list(zip(bounds[:-1], bounds[1:]))
    done = [0]

    def piece(a, b):
        begin = max(0.0, a - overlap_s)
        with youtube.Frames(video_id, LIGHT_HEIGHT, LIGHT_FPS, start=begin, duration=b + overlap_s - begin) as frames:
            watchers = [TableWatcher(t["pool_table_id"], t["calibration"], frames.size, LIGHT_FPS) for t in tables]
            pending = []
            for t, frame in frames:
                for w in watchers:
                    shot = w.feed(t, frame)
                    if shot:
                        pending.append((w.table_id, shot))
            pending += [(w.table_id, s) for w in watchers if (s := w.flush())]
        for table_id, shot in pending:
            if a <= shot["start"] < b:
                on_shot(table_id, shot)
        done[0] += 1
        if on_progress:
            on_progress(done[0], len(pieces))

    with ThreadPoolExecutor(max_workers=workers) as pool:
        for f in [pool.submit(piece, a, b) for a, b in pieces]:
            f.result()  # raises the first error
    return len(pieces)
