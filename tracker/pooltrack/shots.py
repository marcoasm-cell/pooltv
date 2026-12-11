"""Shot segmentation and the per-shot trajectory output."""
import cv2
import numpy as np

from .detector import BALL_D_CM
from .tracking import pocket_of


class OnlineShots:
    """Shot segmentation one frame at a time, for a live stream.

    A shot starts, for ~0.1 s in a row, when a ball that was at rest moves faster than
    move_cms, or any ball moves faster than fast_cms (the cue ball coming out from next to
    the bridge hand). It ends when everything has been still for still_s. Slow nudges (peak
    under min_peak_cms) and very short movements are not shots."""

    def __init__(self, fps, move_cms=12.0, fast_cms=60.0, still_s=0.75, min_peak_cms=30.0, min_len_s=0.3):
        self.fps, self.move, self.fast, self.still = fps, move_cms, fast_cms, still_s
        self.min_peak, self.min_len = min_peak_cms, min_len_s
        self.need = max(2, int(round(0.1 * fps)))
        self.start, self.last_move, self.peak, self.run, self.ids = None, None, 0.0, 0, set()

    def feed(self, t, speeds):
        """speeds: {track_id: (speed, launched)} as Tracker.update returns. Returns the shot
        that has just ended, as {start, end, peak, moving_balls}, or None."""
        fast = max((v for v, _ in speeds.values()), default=0.0)
        launch = max((v for v, rested in speeds.values() if rested), default=0.0)
        moving = fast > self.move
        starting = launch > self.move or fast > self.fast
        self.run = self.run + 1 if (starting if self.start is None else moving) else 0
        if moving:
            self.last_move = t
        if self.start is None:
            if self.run >= self.need:
                self.start, self.peak = t - (self.need - 1) / self.fps, fast
                self.ids = {k for k, (v, _) in speeds.items() if v > self.move}
            return None
        self.peak = max(self.peak, fast)
        self.ids |= {k for k, (v, _) in speeds.items() if v > self.move}
        return self._close() if t - self.last_move >= self.still else None

    def flush(self):
        """The shot still going on when the video ends, if any."""
        return self._close() if self.start is not None else None

    def _close(self):
        shot = {"start": self.start, "end": self.last_move, "peak": self.peak, "moving_balls": len(self.ids)}
        self.start, self.peak, self.ids = None, 0.0, set()
        ok = shot["end"] - shot["start"] >= self.min_len and shot["peak"] >= self.min_peak
        return shot if ok else None


def segment(speed_log, fps, **kw):
    """All the shots of a recorded speed log [(t, speeds)], as (start, end) pairs."""
    seg, out = OnlineShots(fps, **kw), []
    for t, sp in speed_log:
        shot = seg.feed(t, sp)
        if shot:
            out.append(shot)
    last = seg.flush()
    if last:
        out.append(last)
    return [(s["start"], s["end"]) for s in out]


# A shot that moves this many balls is a break (as the backend's MatchShot::BREAK_BALLS)
BREAK_BALLS = 5
BREAK_BLIND_S = 0.5
CUE_RGB = "#f2f2ee"


def shot_balls(tracks, gaps, t0, t1, fps, min_path_cm=8.0, table_cm=None):
    """The balls that moved during [t0, t1], each as [[t, x_cm, y_cm], ...]. The first one to
    move is marked cue: true (colour names are unreliable: striped balls are mostly white).
    With table_cm, a ball that vanished into a pocket gets potted: true and a last point in
    the pocket (the tracker loses it a few cm before). In a break the balls get blind (see
    blind_break), and the rack balls that did not move come too, so the rack is whole."""
    balls, still = [], []
    for tr in tracks:
        pts = [p for p in tr.pts if t0 - 0.2 <= p[0] <= t1 + 0.2]
        if len(pts) < 2:
            continue
        pocket = None
        if table_cm is not None and tr.end <= t1 - 0.3 and len(pts) >= 5:
            pocket = pocket_of(pts, *table_cm, hand=tr.hand_near)
        if pocket is None and len(pts) < max(4, 0.25 * fps):
            continue
        smooth = smooth_points(pts)
        if pocket is not None:
            last = smooth[-1]
            back = [p for p in pts if p[0] >= pts[-1][0] - 0.2]
            speed = np.hypot(pts[-1][1] - back[0][1], pts[-1][2] - back[0][2]) / max(pts[-1][0] - back[0][0], 1e-3)
            dist = np.hypot(pocket[0] - last[1], pocket[1] - last[2])
            smooth.append((last[0] + min(0.5, dist / max(speed, 40.0)), pocket[0], pocket[1]))
        xy = np.array([p[1:] for p in smooth])
        moved = not (np.hypot(*(xy[-1] - xy[0])) < min_path_cm and np.abs(np.diff(xy, axis=0)).sum() < 2 * min_path_cm)
        rgb, striped = tr.look()
        if pts[-1][0] - pts[0][0] < 1.0 and cloth_coloured(tr.paint):
            continue  # a moment of cloth taken for a ball (a reflection, a blurred edge)
        (balls if moved else still).append({
            "id": tr.id,
            "cls": tr.label(),
            "rgb": rgb,
            "striped": striped,
            "points": [[round(p[0], 3), round(p[1], 1), round(p[2], 1)] for p in smooth],
            "gaps": [[round(a, 3), round(b, 3)] for a, b in gaps.get(tr.id, []) if a >= t0 - 0.2 and b <= t1 + 0.2],
            # a player was over it, it was not seen (the reason for a stretch of its path not seen)
            "covered": [[round(a, 3), round(b, 3)] for a, b in tr.covered if b >= t0 - 0.2 and a <= t1 + 0.2],
            "potted": pocket is not None,
            # seen last well before the end and not into a pocket: the tracker lost it (a
            # fast ball, a swap); it goes on as another of these balls
            "lost": pocket is None and pts[-1][0] < t1 - 0.3,
            "white": tr.white or 0.0,
            "tint": tr.tint_rgb(),
            "onset": motion_onset(tr, min(t1, t0 + 0.5)) if tr.start <= t0 + 0.5 else pts[0][0],
        })
    if balls:
        first = min(balls, key=lambda b: b["onset"])
        for b in balls:
            b["cue"] = b is first
        if len(balls) >= BREAK_BALLS:
            balls += rack_neighbours(balls, still, t0)
            blind_break(balls, first)
        one_white(balls)
        for b in balls:
            del b["onset"], b["white"], b["tint"]
    return balls


def cloth_coloured(paint):
    """The (BGR) colour of the blue cloth itself: no ball has it (the blue balls are much darker)."""
    if paint is None:
        return False
    hsv = cv2.cvtColor(np.uint8([[np.clip(paint, 0, 255)]]), cv2.COLOR_BGR2HSV)[0, 0]
    return 88 <= hsv[0] <= 104 and hsv[1] >= 110 and hsv[2] >= 170


def rack_neighbours(balls, still, t0):
    """In a break, the balls that stayed where they were racked: those touching a rack
    ball (one that moved, or another of these) when the shot began."""
    at_start = lambda b: b["points"][0][1:] if b["points"][0][0] <= t0 + 0.5 else None
    racked = [p for b in balls if (p := at_start(b)) is not None]
    out, added = [], True
    while added:
        added = False
        for b in still:
            p = at_start(b)
            if b in out or p is None:
                continue
            if any(np.hypot(p[0] - q[0], p[1] - q[1]) < 1.3 * BALL_D_CM for q in racked):
                for q in b["points"]:
                    q[1], q[2] = p[0], p[1]  # at rest: no shaking
                b["cue"] = False
                out.append(b)
                racked.append(p)
                added = True
    return out


def one_white(balls):
    """There is one cue ball: of the balls that look white, the whitest. The others are
    striped ones that showed mostly their white side: drawn striped, in their stripe's colour."""
    whites = [b for b in balls if b["white"] >= 0.6 and not b.get("approach")]
    for b in sorted(whites, key=lambda b: -b["white"])[1:]:
        b["striped"] = True
        b["rgb"] = b["tint"] or b["rgb"]


def blind_break(balls, cue):
    """A break: the cue ball hits the rack as a blurred streak at 6-9 m/s and for a moment
    the tracker cannot tell the balls apart (they swap tracks). Each ball drops its points
    from the contact (the first rack ball to move) until they have spread out
    (BREAK_BLIND_S later) and gets blind: [from, to]: its path stops at the rack and starts
    again where it was seen for sure. The pocket point of a potted ball stays.
    The cue ball's track goes on, after the contact, as whichever ball it swapped to: its
    way to the rack becomes a ball of its own (approach: true, white) and the rest another."""
    others = [b["onset"] for b in balls if b is not cue]
    contact = max(cue["onset"], min(others))
    settle = contact + BREAK_BLIND_S
    for b in balls:
        pts = b["points"]
        keep = [p for p in pts[:-1] if p[0] <= contact or p[0] >= settle] + pts[-1:]
        b["points"] = keep
        b["blind"] = [round(contact, 3), round(settle, 3)]
    before = [p for p in cue["points"] if p[0] <= contact]
    after = [p for p in cue["points"] if p[0] > contact]
    if len(before) >= 2 and after:
        # too fast to be seen all the way (a streak): it ends touching the first rack ball to move
        racked = [b for b in balls if b is not cue and b["points"][0][0] <= contact]
        hit = min(racked, key=lambda b: b["onset"]) if racked else None
        if hit is not None:
            hx, hy = next((p[1], p[2]) for p in reversed(hit["points"]) if p[0] <= contact)
            lx, ly = before[-1][1], before[-1][2]
            far = np.hypot(lx - hx, ly - hy)
        if hit is not None and far > 2 * BALL_D_CM:
            f = BALL_D_CM / far
            # (a break shot runs at ~7 m/s; the contact is only known to ~0.2 s)
            t_hit = min(settle, max(contact, before[-1][0] + far / 700.0))
            before.append([round(t_hit, 3), round(hx + (lx - hx) * f, 1), round(hy + (ly - hy) * f, 1)])
        balls.append({**cue, "id": -cue["id"] - 1, "points": before, "approach": True, "rgb": CUE_RGB,
                      "striped": False, "potted": False, "lost": False, "white": 1.0,
                      "covered": [c for c in cue.get("covered", []) if c[0] <= contact]})
        cue.update(points=after, cue=False)


def smooth_points(pts, spike_cm=6.0, still_cm=1.5, window_s=0.15, corner_deg=30.0):
    """A ball's [(t, x, y)] without the detection's jitter, keeping the bounces sharp:
    - a lone point off the path and back (a wrong detection) goes;
    - while the ball is at rest (its mean position over the window_s before and the one
      after are under still_cm apart: slower than ~10 cm/s) it stays put, at the median of
      the rest instead of scribbling around it;
    - while it rolls, each point is averaged with its 2 neighbours on each side
      (weights 1 2 3 2 1), never across a corner (a cushion or a collision: the direction
      turns by more than corner_deg)."""
    P = np.array(pts, float)
    if len(P) < 5:
        return [tuple(p) for p in P]

    keep = [0]
    for i in range(1, len(P) - 1):
        a, b, c = P[keep[-1]], P[i], P[i + 1]
        f = (b[0] - a[0]) / (c[0] - a[0]) if c[0] > a[0] else 0.5
        off = np.hypot(*(b[1:] - (a[1:] + (c[1:] - a[1:]) * f)))
        if off > spike_cm and np.hypot(*(c[1:] - a[1:])) < 0.5 * np.hypot(*(b[1:] - a[1:])):
            continue
        keep.append(i)
    keep.append(len(P) - 1)
    P = P[keep]
    t, xy = P[:, 0], P[:, 1:].copy()
    n = len(P)

    lo = np.searchsorted(t, t - window_s)
    hi = np.searchsorted(t, t + window_s, side="right")
    csum = np.vstack([[0.0, 0.0], np.cumsum(xy, axis=0)])
    idx = np.arange(n)
    before = (csum[idx + 1] - csum[lo]) / (idx + 1 - lo)[:, None]
    after = (csum[hi] - csum[idx]) / (hi - idx)[:, None]
    still = np.hypot(*(after - before).T) < still_cm

    corner = np.zeros(n, bool)
    for i in range(2, n - 2):
        u, v = xy[i] - xy[i - 2], xy[i + 2] - xy[i]
        nu, nv = np.hypot(*u), np.hypot(*v)
        if nu > 1 and nv > 1 and np.dot(u, v) / (nu * nv) < np.cos(np.radians(corner_deg)):
            corner[i] = True

    out = xy.copy()
    i = 0
    while i < n:
        if still[i]:
            j = i
            while j + 1 < n and still[j + 1]:
                j += 1
            out[i:j + 1] = np.median(xy[i:j + 1], axis=0)
            i = j + 1
            continue
        if not corner[i]:
            acc, wsum = np.zeros(2), 0.0
            for k, w in ((-2, 1), (-1, 2), (0, 3), (1, 2), (2, 1)):
                j = i + k
                if not 0 <= j < n or still[j]:
                    continue
                # not across a corner: stop at it (it may be the end point of the window)
                between = range(min(i, j) + 1, max(i, j))
                if any(corner[m] for m in between):
                    continue
                acc += w * xy[j]
                wsum += w
            out[i] = acc / wsum
        i += 1
    return [(t[k], out[k][0], out[k][1]) for k in range(n)]


def path_length(ball):
    xy = np.array([p[1:] for p in ball["points"]])
    return float(np.hypot(*np.diff(xy, axis=0).T).sum()) if len(xy) > 1 else 0.0


def motion_onset(track, t, still_cms=5.0, window=0.2):
    """Walking back from t, when did this ball start its current movement?"""
    pts = [p for p in track.pts if p[0] <= t]
    onset = t
    for i in range(len(pts) - 1, 0, -1):
        j = i
        while j > 0 and pts[i][0] - pts[j][0] < window:
            j -= 1
        dt = pts[i][0] - pts[j][0]
        if dt <= 0 or np.hypot(pts[i][1] - pts[j][1], pts[i][2] - pts[j][2]) / max(dt, window) <= still_cms:
            break
        onset = pts[j][0]
    return onset


def refine_starts(shot_times, tracks, max_back=3.0):
    """A shot is noticed when a ball is seen moving; the cue ball may have been rolling
    already (it left from under the bridge hand). Move each start back to the onset of the
    earliest movement still going on, without overlapping the previous shot."""
    out, prev_end = [], -1e9
    for s0, s1 in shot_times:
        onset = s0
        for tr in tracks:
            if tr.start <= s0 + 0.2 <= tr.end + 0.2:
                onset = min(onset, motion_onset(tr, s0 + 0.2))
        out.append((max(onset, s0 - max_back, prev_end), s1))
        prev_end = s1
    return out
