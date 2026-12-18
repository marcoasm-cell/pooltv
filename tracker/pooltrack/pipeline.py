"""Run detection + tracking + shot segmentation over a video file or stream."""
import time

import cv2
import numpy as np

from . import shots as shots_mod
from .detector import Detector
from .tracking import Tracker, stitch

MIN_SHOT_PATH_CM = 15.0  # all balls together must roll at least this far
MIN_SINGLE_BALL_CM = 25.0  # a lone ball that rolls less than this was placed by hand
# The clubs' cameras film at ~24 fps and the stream is 30: about one frame in five is a copy
# of the last. Fed to the tracker, the balls stop for a frame and then jump. On the table's
# area a copy changes almost no pixel (0-2 at 720p, the encoder's noise) while any ball
# rolling, even slowly, changes dozens: such frames are skipped.
REPEAT_LEVEL = 24  # grey levels: a pixel changed
REPEAT_PIXELS = 3e-5  # fraction of the table's area changed, under which a frame is a copy
COVER_EVERY_S = 0.2  # while a player covers a ball, the shape of what covers it is kept this often


class RepeatedFrames:
    """Tells frames that repeat the last one on the table's area (roi: x0, y0, x1, y1)."""

    def __init__(self, roi):
        self.roi = [int(v) for v in roi]
        self.last = None

    def repeat(self, frame):
        x0, y0, x1, y1 = self.roi
        grey = cv2.cvtColor(frame[y0:y1, x0:x1], cv2.COLOR_BGR2GRAY)
        same = self.last is not None and np.count_nonzero(cv2.absdiff(grey, self.last) > REPEAT_LEVEL) <= max(2, REPEAT_PIXELS * grey.size)
        self.last = grey
        return same


def video_frames(source, fps=0.0, scale=1.0, start=0.0, end=None):
    """(t, frame) of a video file, every frame or `fps` of them a second."""
    cap = cv2.VideoCapture(source)
    if not cap.isOpened():
        raise IOError(f"cannot open {source}")
    vfps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    step = max(1, round(vfps / fps)) if fps else 1
    if start:
        cap.set(cv2.CAP_PROP_POS_MSEC, start * 1000)
    fi = int(round(start * vfps)) - 1
    while cap.grab():
        fi += 1
        t = fi / vfps
        if end is not None and t > end:
            break
        if fi % step:
            continue
        ok, frame = cap.retrieve()
        if not ok:
            break
        if scale != 1.0:
            frame = cv2.resize(frame, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
        yield t, frame


def source_fps(source, fps=0.0):
    vfps = cv2.VideoCapture(source).get(cv2.CAP_PROP_FPS) or 30.0
    return vfps / (max(1, round(vfps / fps)) if fps else 1)


def run(source, calib, fps=0.0, scale=1.0, start=0.0, end=None, trajectories=True):
    """fps: frames per second to process (0 = all); scale: shrink frames first (0.5 turns
    720p into 360p). Light mode is e.g. fps=6, scale=0.5, trajectories=False."""
    if scale != 1.0:
        calib = dict(calib, roi=[int(round(c * scale)) for c in calib["roi"]],
                     H=(np.array(calib["H"]) @ np.diag([1 / scale, 1 / scale, 1])).tolist())
    frames = video_frames(source, fps, scale, start, end)
    return run_frames(frames, calib, source_fps(source, fps), trajectories)


def run_frames(frames, calib, fps, trajectories=True):
    """Shots (and their balls' paths) in a sequence of (t, frame) at `fps`, frames at the
    size the calibration is for."""
    det = Detector(calib, hand_memory=round(0.4 * fps))
    trk = Tracker(*calib["table_cm"], dt=1 / fps)
    seg = shots_mod.OnlineShots(fps)
    found, n, repeated = [], 0, 0
    covers, last_cover = [], -1e9  # [(t, polygons)]: what the players covered, while they hid a ball
    # On demand only: the light mode reads 6 frames a second, a repeat there is rare
    repeats = RepeatedFrames(calib["roi"]) if trajectories else None
    t_wall, t_cpu = time.perf_counter(), time.process_time()
    for t, frame in frames:
        if repeats and repeats.repeat(frame):
            repeated += 1
            n += 1
            continue
        seen = det.detect(frame)
        shot = seg.feed(t, trk.update(t, seen))
        if trajectories and trk.covering and t - last_cover >= COVER_EVERY_S:
            polys = seen.shapes()
            if polys:
                covers.append((t, polys))
                last_cover = t
        if shot:
            found.append(shot)
        n += 1
    last = seg.flush()
    if last:
        found.append(last)
    wall = time.perf_counter() - t_wall
    cpu = time.process_time() - t_cpu  # all threads, decoding included
    out = []
    if trajectories:
        tracks, gaps = stitch(trk.all_tracks(), *calib["table_cm"])
        starts = shots_mod.refine_starts([(s["start"], s["end"]) for s in found], tracks)
        for s, (s0, _) in zip(found, starts):
            s["start"] = s0
    for s in found:
        shot = {"start": round(s["start"], 2), "end": round(s["end"], 2), "moving_balls": s["moving_balls"]}
        if trajectories:
            shot["balls"] = shots_mod.shot_balls(tracks, gaps, s["start"], s["end"], fps, table_cm=calib["table_cm"])
            shot["covers"] = [[round(t, 3), p] for t, p in covers if s["start"] - 0.2 <= t <= s["end"] + 0.2]
            paths = [shots_mod.path_length(b) for b in shot["balls"]]
            if sum(paths) < MIN_SHOT_PATH_CM or len(paths) == 1 and paths[0] < MIN_SINGLE_BALL_CM:
                continue  # a ball nudged or put down by hand, not a shot
        out.append(shot)
    return {
        "fps_processed": round(fps, 2), "frames": n, "repeated_frames": repeated,
        "video_s": round(n / fps, 1), "wall_s": round(wall, 2), "cpu_s": round(cpu, 2),
        "table_cm": calib["table_cm"], "shots": out,
    }
