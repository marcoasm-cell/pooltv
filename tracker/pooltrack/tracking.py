"""Frame-to-frame ball tracking, and stitching of tracks broken by occlusion.

The tracker predicts each ball with constant velocity, bouncing off the cushions, so a
ball hidden for a few frames (a player's head, the motion blur of a hard shot) is picked
up again where it should be. When it still loses a ball, stitch() joins the two pieces
afterwards, using the time gap, the distance and the colour.
"""
import numpy as np

from .detector import BALL_D_CM, pockets

R = BALL_D_CM / 2
MAX_SPEED = 900.0  # cm/s, a hard break
STILL_CMS = 5.0  # below this a ball is at rest
COLOUR_CM_PER_UNIT = 0.25  # 1 cm of distance is worth 4 Lab units of colour difference
REST_S = 0.5  # a shot starts with a ball that was at rest at least this long


def colour_distance(a, b):
    return float(np.linalg.norm(np.subtract(a, b))) if a is not None else 0.0


def colour_name(lab):
    """lab = (L/2, a, b) as in Detection.colour (OpenCV 8-bit Lab, neutral a = b = 128)."""
    half_l, a, b = lab
    if half_l < 50:
        return "black"
    da, db = a - 128, b - 128
    if np.hypot(da, db) < 10:
        return "white"
    angle = np.degrees(np.arctan2(db, da)) % 360
    if angle < 35 or angle > 330:
        return "red"
    if angle < 110:
        return "yellow"
    return "other"


def compatible(a, b):
    """Colour classes that can be the same ball (lighting makes "other" ambiguous)."""
    return a == b or "other" in (a, b)


class Track:
    __slots__ = ("id", "pos", "vel", "last_t", "pts", "cls", "occluded", "still_since", "launched", "colour", "hand_near",
                 "paint", "white", "tint", "packed", "covered")

    def __init__(self, tid, t, x, y, cls, colour=None):
        self.id, self.pos, self.vel, self.last_t = tid, np.array([x, y], float), np.zeros(2), t
        self.pts, self.cls, self.occluded = [(t, x, y)], [cls], False
        self.still_since = t  # since when it has been at rest (None while moving)
        self.launched = False
        self.colour = None if colour is None else np.array(colour, float)
        self.hand_near = False  # a hand was over it just after it was last seen
        self.paint, self.white = None, None  # its colour as seen (see Detection.paint), averaged
        self.tint = None  # and its coloured part's (Detection.tint)
        self.packed = False  # last seen inside a patch of touching balls (a rack)
        self.covered = []  # [[t0, t1]]: not seen while a player (hand, arm, head) was over it

    def cover(self, t, dt):
        """Not seen at t with a player over it: extend the current covered stretch, or start one."""
        if self.covered and t - self.covered[-1][1] <= 2.5 * dt:
            self.covered[-1][1] = t
        else:
            self.covered.append([t, t])

    @property
    def start(self):
        return self.pts[0][0]

    @property
    def end(self):
        return self.pts[-1][0]

    def look(self):
        """How to draw it: ("#rrggbb", striped)."""
        if self.paint is None:
            return "#d8d8d8", False
        b, g, r = (int(round(min(255, max(0, c)))) for c in self.paint)
        return f"#{r:02x}{g:02x}{b:02x}", 0.3 <= self.white < 0.6

    def tint_rgb(self):
        """The colour of its coloured part ("#rrggbb"), or None: for a "white" ball that
        is not the cue ball (a striped one, the stripe turned away)."""
        if self.tint is None:
            return None
        b, g, r = (int(round(min(255, max(0, c)))) for c in self.tint)
        return f"#{r:02x}{g:02x}{b:02x}"

    def label(self):
        """Colour name from the colour signature (steadier than the per-frame classes)."""
        if self.colour is None:
            known = [c for c in self.cls if c != "other"] or self.cls
            return max(set(known), key=known.count)
        return colour_name(self.colour)

    def rested(self, t):
        """Call once per matched frame. True while the ball is moving after a proper rest
        (still for REST_S), as the cue ball before a shot; False for a ball that was just
        put down by hand or that is still."""
        if self.speed_at_end() <= STILL_CMS:
            if self.still_since is None:
                self.still_since = t
            self.launched = False
            return False
        if self.still_since is not None:
            self.launched = t - self.still_since >= REST_S
            self.still_since = None
        return self.launched

    def speed_at_end(self, window=0.2):
        """Displacement over the last `window` seconds: robust to the half-cm jitter of the
        detection (two balls touching, the cue tip next to a ball), unlike frame-to-frame speed."""
        t0 = self.end - window
        first = next((p for p in reversed(self.pts) if p[0] <= t0), self.pts[0])
        last = self.pts[-1]
        dt = last[0] - first[0]
        if dt <= 0:
            return 0.0
        return float(np.hypot(last[1] - first[1], last[2] - first[2]) / max(dt, window))


class Tracker:
    def __init__(self, table_w, table_h, dt, keep_s=4.0, history_s=None):
        """history_s: keep only this many seconds of each ball's path, and forget finished
        tracks (a live watched for hours, where only shot start/end matter)."""
        self.W, self.H, self.dt, self.keep_s, self.history_s = table_w, table_h, dt, keep_s, history_s
        self.active, self.done, self._next = [], [], 0
        self.covering = False  # in the last frame, some ball was not seen with a player over it

    def _retire(self, tr):
        if self.history_s is None:
            self.done.append(tr)

    def predict(self, tr, t):
        """Constant velocity with cushion bounces (a mirror on each cushion)."""
        p = tr.pos + tr.vel * (t - tr.last_t)
        v = tr.vel.copy()
        for k, lim in ((0, self.W), (1, self.H)):
            lo, hi = R, lim - R
            for _ in range(4):
                if p[k] < lo:
                    p[k], v[k] = 2 * lo - p[k], -v[k]
                elif p[k] > hi:
                    p[k], v[k] = 2 * hi - p[k], -v[k]
        return p, v

    def update(self, t, frame):
        """frame: detector.FrameResult. Returns {track_id: (speed cm/s, launched)} for the balls
        that are moving or in view; launched: the ball was at rest for REST_S before moving."""
        dets = frame.balls
        self.covering = False
        preds = [self.predict(tr, t) for tr in self.active]
        used_t, used_d, speeds = set(), set(), {}

        def match(gate_of, same_colour):
            pairs = []
            for ti, tr in enumerate(self.active):
                if ti in used_t:
                    continue
                gate = gate_of(tr, t - tr.last_t)
                for di, d in enumerate(dets):
                    if di in used_d or same_colour and not compatible(tr.label(), d.cls):
                        continue
                    dist = np.hypot(preds[ti][0][0] - d.x, preds[ti][0][1] - d.y)
                    if dist <= gate:
                        # when two balls touch (a collision), the colour decides
                        cost = dist + COLOUR_CM_PER_UNIT * colour_distance(tr.colour, d.colour)
                        pairs.append((cost, ti, di))
            for dist, ti, di in sorted(pairs):
                if ti not in used_t and di not in used_d:
                    used_t.add(ti)
                    used_d.add(di)
                    self._assign(self.active[ti], dets[di], t, preds[ti], speeds)

        # 1) near the prediction: a still ball may start at up to ~150 cm/s, a moving one
        #    may change its speed by half
        match(lambda tr, gap: 4 + max(0.5 * np.hypot(*tr.vel), 150) * gap, False)
        # 2) what is left, same colour, up to the fastest possible ball: the cue ball leaving
        #    its spot on a hard shot, or a ball after a collision
        match(lambda tr, gap: 4 + MAX_SPEED * gap, True)

        keep = []
        for ti, tr in enumerate(self.active):
            if ti not in used_t:
                tr.occluded = frame.intruded(*preds[ti][0])
                under = tr.occluded or frame.intruded(*tr.pos)
                if under:
                    tr.cover(t, self.dt)
                    self.covering = True
                if t - tr.last_t <= 0.4 and under:
                    tr.hand_near = True  # taken by a hand, if it does not come back
                moving = tr.speed_at_end() > STILL_CMS
                if tr.occluded and moving and t - tr.last_t < 2.0:
                    speeds[tr.id] = (tr.speed_at_end(), False)  # hidden but rolling: shot goes on
                if not tr.occluded:
                    tr.vel *= 0.85  # should be visible and is not: stop trusting its velocity
                    if moving and t - tr.last_t > 0.3:
                        self._retire(tr)  # potted, or lost: stitch() may join it later
                        continue
            if t - tr.last_t < self.keep_s:
                keep.append(tr)
            else:
                self._retire(tr)
        self.active = keep
        for di, d in enumerate(dets):
            if di not in used_d:
                tr = Track(self._next, t, d.x, d.y, d.cls, d.colour)
                tr.paint, tr.white = np.array(d.paint, float), d.white
                tr.tint = None if d.tint is None else np.array(d.tint, float)
                self.active.append(tr)
                speeds[self._next] = (0.0, False)
                self._next += 1
        return speeds

    def _assign(self, tr, d, t, pred, speeds):
        gap = t - tr.last_t
        p = np.array([d.x, d.y])
        pred_p, pred_v = pred
        # velocity from the measurement; over a gap, keep the direction the bounce model gives
        v_meas = (p - tr.pos) / gap if gap <= 2.5 * self.dt else pred_v + (p - pred_p) / gap
        tr.vel = 0.7 * v_meas + 0.3 * pred_v
        tr.pos, tr.last_t, tr.occluded, tr.hand_near = p, t, False, False
        tr.pts.append((t, d.x, d.y))
        if self.history_s is not None and len(tr.pts) > 8 and tr.pts[0][0] < t - self.history_s:
            del tr.pts[: len(tr.pts) // 2]
            tr.covered = [c for c in tr.covered if c[1] >= tr.pts[0][0]]
        tr.cls.append(d.cls)
        # colour signature: learnt mostly while still (moving balls blur into the cloth)
        alpha = 0.1 if tr.speed_at_end() <= STILL_CMS else 0.02
        tr.colour = (1 - alpha) * tr.colour + alpha * np.array(d.colour) if tr.colour is not None else np.array(d.colour, float)
        if tr.paint is None:
            tr.paint, tr.white = np.array(d.paint, float), d.white
        else:
            tr.paint = (1 - alpha) * tr.paint + alpha * np.array(d.paint, float)
            tr.white = (1 - alpha) * tr.white + alpha * d.white
        if d.tint is not None:
            tr.tint = np.array(d.tint, float) if tr.tint is None else (1 - alpha) * tr.tint + alpha * np.array(d.tint, float)
        tr.packed = d.packed
        launched = tr.rested(t)
        # inside a rack the positions found shake from frame to frame: that is not a shot
        # (the cue ball starts the break, and the balls are told apart as they leave it)
        speeds[tr.id] = (0.0, False) if d.packed else (tr.speed_at_end(), launched)

    def all_tracks(self):
        return self.done + self.active


POT_NEAR_CM = 25.0  # a ball that vanishes this close to a pocket, heading for it, was potted
POT_CLOSE_CM = 12.0  # this close it was potted whichever way it was going
POT_MIN_CMS = 20.0  # slower, it stopped at the jaws (where it is not looked for)


def pocket_of(pts, table_w, table_h, hand=False):
    """The pocket a ball went into, from its path's last points [(t, x, y)], or None: it
    vanished near a pocket, still rolling, towards it (the tracker does not look right
    around the pockets, see detector.DARK_POCKET_CM). hand: a hand was over it then (a
    player picking it up)."""
    if hand:
        return None
    last = np.array(pts[-1][1:], float)
    best = min(pockets(table_w, table_h), key=lambda p: np.hypot(*(last - p)))
    to_pocket = np.array(best, float) - last
    d = float(np.hypot(*to_pocket))
    if d > POT_NEAR_CM:
        return None
    back = [p for p in pts if p[0] >= pts[-1][0] - 0.2]
    move = last - np.array(back[0][1:], float)
    speed = np.hypot(*move) / max(pts[-1][0] - back[0][0], 1e-3)
    if speed < POT_MIN_CMS:
        return None
    if d <= POT_CLOSE_CM:
        return best
    return best if np.dot(move, to_pocket) / (np.hypot(*move) * d) > 0.8 else None


def stitch(tracks, table_w, table_h, max_gap=2.0):
    """Join tracks that are the same ball, split by an occlusion. Returns the new track list
    and, per track id, the time gaps that were bridged."""
    tracks = sorted(tracks, key=lambda tr: tr.start)
    cands = []
    for a in tracks:
        a_end = np.array(a.pts[-1][1:])
        if pocket_of(a.pts, table_w, table_h, a.hand_near) is not None:
            continue  # potted, not hidden
        va = a.speed_at_end()
        for b in tracks:
            gap = b.start - a.end
            if b is a or not (0 < gap <= max_gap):
                continue
            if not compatible(a.label(), b.label()):
                continue
            d = float(np.hypot(*(np.array(b.pts[0][1:]) - a_end)))
            if va < 15 and d > 8:
                continue  # was still, reappears elsewhere: picked up and placed by hand
            if d > 8 + min(MAX_SPEED, max(va, 60) * 1.5) * gap:
                continue
            cands.append((gap + d / 200, a, b))
    cands.sort(key=lambda c: c[0])
    nxt, prv = {}, {}
    for _, a, b in cands:
        if a.id in nxt or b.id in prv:
            continue
        nxt[a.id], prv[b.id] = b, a
    out, gaps = [], {}
    for tr in tracks:
        if tr.id in prv:
            continue
        g = []
        cur = tr
        while cur.id in nxt:
            b = nxt.pop(cur.id)
            g.append((tr.pts[-1][0], b.start))
            tr.pts += b.pts
            tr.cls += b.cls
            tr.covered += b.covered
            tr.hand_near = b.hand_near  # how the joined track ends
            cur = b
        out.append(tr)
        gaps[tr.id] = g
    return out, gaps
