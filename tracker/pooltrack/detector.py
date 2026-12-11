"""Ball detection with classical computer vision.

Balls are found in the camera image, where they are round, and only their centres are
mapped to table cm through the homography (in the rectified image a sphere is stretched).

Besides the balls, every frame yields an "intrusion" mask: hands, arms, heads and bodies
over the cloth. Balls inside it are not reported, so a ball moved by hand never counts
as a shot and hands are never mistaken for balls.
"""
from collections import deque
from dataclasses import dataclass

import cv2
import numpy as np

BALL_D_CM = 5.72
SHADOW_SLOPE = 0.5  # a shadow is below its ball, within ~27 degrees of straight down
DARK_OF_CLOTH = 0.72  # a ball this much darker than the cloth (the blue one on a blue cloth)
DARK_POCKET_CM, BRIGHT_POCKET_CM, SHADED_POCKET_CM = 7.0, 4.5, 11.0  # around the pockets, where balls are not looked for
RACK_MIN_AREAS = 9  # a patch of touching balls this big (in ball areas) may be the rack
RACK_MIN_BALLS = 12  # of the 15 places of the rack, at least these must be covered by balls


def cloth_mask(hsv):
    """Blue cloth. Tuned on the CP Vila Nova tables; other cloths need other ranges."""
    return cv2.inRange(hsv, (85, 110, 70), (118, 255, 255))


def pockets(w, h):
    """The 6 pockets, in table cm: the corners and the middle of the two long sides."""
    corners = [(0, 0), (w, 0), (0, h), (w, h)]
    middle = [(0, h / 2), (w, h / 2)] if h >= w else [(w / 2, 0), (w / 2, h)]
    return corners + middle


def classify(h, s, v):
    if s < 55:
        return "white"
    if h < 12 or h > 165:
        return "red"
    if h < 40:
        return "yellow"
    return "other"


@dataclass
class Detection:
    x: float  # cm
    y: float  # cm
    cls: str
    colour: tuple = (0.0, 0.0, 0.0)  # mean Lab of the ball's core (lightness halved), to tell balls apart
    paint: tuple = (0.0, 0.0, 0.0)  # the ball's own colour (BGR), for drawing it
    white: float = 0.0  # share of the ball that is white: ~1 cue ball, ~0.5 striped, ~0.15 solid
    packed: bool = False  # found inside a patch of touching balls: its position is rougher
    tint: tuple = None  # the colour of its coloured part (BGR), when any shows: a striped ball's stripe


@dataclass
class FrameResult:
    balls: list
    intrusion: np.ndarray  # mask in crop pixels (255 = hand/arm/body, dilated)
    detector: "Detector"

    def intruded(self, x_cm, y_cm):
        """True when the table point is under or next to a hand/arm."""
        px, py = self.detector.to_px(x_cm, y_cm)
        hgt, wid = self.intrusion.shape
        return 0 <= px < wid and 0 <= py < hgt and self.intrusion[py, px] > 0

    def shapes(self, ppc=2.0, eps_cm=1.5, min_area_cm2=30.0):
        """The intrusion as it falls on the cloth, seen from above: polygons [[x_cm, y_cm], ...].
        A player's arm or head projects onto the cloth stretched away from the camera:
        that is the part of the table the camera does not see. ppc: pixels per cm the mask
        is traced at; eps_cm: how much the outline is simplified; smaller patches are left out."""
        d = self.detector
        to_top = np.diag([ppc / d.ppc, ppc / d.ppc, 1.0]) @ d.H  # crop px -> top view at ppc
        top = cv2.warpPerspective(self.intrusion, to_top, (int(d.W * ppc), int(d.Hcm * ppc)), flags=cv2.INTER_NEAREST)
        cnts, _ = cv2.findContours(top, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
        out = []
        for c in cnts:
            if cv2.contourArea(c) < min_area_cm2 * ppc * ppc:
                continue
            poly = cv2.approxPolyDP(c, eps_cm * ppc, True).reshape(-1, 2) / ppc
            if len(poly) >= 3:
                out.append([[round(float(x), 1), round(float(y), 1)] for x, y in poly])
        return out


class Detector:
    def __init__(self, calib, scale=1.0, hand_memory=1):
        """hand_memory: frames a hand stays marked after it was last seen (hands are not
        recognised in every frame, e.g. a black glove holding the cue ball)."""
        self._hands = deque(maxlen=max(1, hand_memory))
        self.W, self.Hcm = calib["table_cm"]
        self.ppc = calib["px_per_cm"]
        x0, y0, x1, y1 = calib["roi"]
        self.crop = [int(round(c * scale)) for c in (x0, y0, x1, y1)]
        self.H_frame = np.array(calib["H"]) @ np.diag([1 / scale, 1 / scale, 1])  # frame px -> rectified px
        # crop px -> rectified px
        self.H = self.H_frame @ np.array([[1, 0, self.crop[0]], [0, 1, self.crop[1]], [0, 0, 1]], float)
        self.Hinv = np.linalg.inv(self.H)
        self.size = (int(self.W * self.ppc), int(self.Hcm * self.ppc))
        crop_size = (self.crop[2] - self.crop[0], self.crop[3] - self.crop[1])

        def back(mask):
            return cv2.warpPerspective(mask, self.Hinv, crop_size, flags=cv2.INTER_NEAREST)

        # ball radius in crop pixels, measured at the centre of the table
        c = np.float32([[[self.W / 2, self.Hcm / 2], [self.W / 2 + BALL_D_CM, self.Hcm / 2]]]) * self.ppc
        p = cv2.perspectiveTransform(c, self.Hinv)[0]
        self.r = float(np.hypot(*(p[1] - p[0]))) / 2
        self.ball_area = np.pi * self.r ** 2

        # where balls are looked for: the cloth minus 1 cm at the cushions and the pockets.
        # The black ball is not looked for within 7 cm of a pocket (the hole is as dark as
        # it); the light ones up to 4.5 cm from it, to see them go in (no false ones there
        # in 15 min of CP Vila Nova)
        def area(pocket_cm):
            valid = np.zeros(self.size[::-1], np.uint8)
            m = int(self.ppc)
            valid[m:-m, m:-m] = 255
            for px, py in pockets(self.W, self.Hcm):
                cv2.circle(valid, (int(px * self.ppc), int(py * self.ppc)), int(pocket_cm * self.ppc), 0, -1)
            return back(valid)

        self.valid = area(DARK_POCKET_CM)
        self.valid_bright = area(BRIGHT_POCKET_CM)
        self.valid_shaded = area(SHADED_POCKET_CM)
        # the whole cloth, and a band along its edge (arms always cross it)
        table = np.full(self.size[::-1], 255, np.uint8)
        self.table = back(table)
        k = max(3, int(self.r * 0.5)) * 2 + 1
        self.border = cv2.subtract(self.table, cv2.erode(self.table, np.ones((k, k), np.uint8)))

        rr = int(round(self.r * 0.55)) * 2 + 1
        self.k_thin = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (rr, rr))  # removes the cue
        dd = int(round(self.r * 1.1)) * 2 + 1
        self.k_halo = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (dd, dd))  # ~3 cm around a hand

    # -- coordinates -------------------------------------------------------
    def to_cm(self, cx, cy):
        p = cv2.perspectiveTransform(np.float32([[[cx, cy]]]), self.H)[0, 0] / self.ppc
        return float(p[0]), float(p[1])

    def to_px(self, x_cm, y_cm):
        p = cv2.perspectiveTransform(np.float32([[[x_cm * self.ppc, y_cm * self.ppc]]]), self.Hinv)[0, 0]
        return int(round(p[0])), int(round(p[1]))

    def crop_of(self, frame):
        x0, y0, x1, y1 = self.crop
        return frame[y0:y1, x0:x1]

    def rectify(self, frame):
        return cv2.warpPerspective(frame, self.H_frame, self.size)

    # -- detection ---------------------------------------------------------
    def detect(self, frame):
        img = self.crop_of(frame)
        hsv = cv2.cvtColor(img, cv2.COLOR_BGR2HSV)
        lab = cv2.cvtColor(img, cv2.COLOR_BGR2LAB)
        not_cloth = cv2.bitwise_not(cloth_mask(hsv))
        v = hsv[..., 2]
        self._hands.append(self._intrusion(not_cloth, v))
        intrusion = self._hands[0].copy()
        for m in list(self._hands)[1:]:
            cv2.bitwise_or(intrusion, m, intrusion)

        # light balls: off-cloth and bright (excludes the shadows)
        bright = cv2.bitwise_and(cv2.bitwise_and(not_cloth, self.valid_bright), (v >= 120).astype(np.uint8) * 255)
        # black ball: dark. It reflects the blue cloth, so the cloth mask is not used for it;
        # the shadows next to light balls are discarded below.
        # The blue and dark green balls have the cloth's hue: they are told by being much
        # darker than it (the cloth's own brightness, measured on this frame)
        cloth_v = float(np.median(v[cloth_px])) if (cloth_px := (not_cloth == 0) & (self.table > 0)).any() else 255.0
        # (not next to the pockets, where the jaws' shade is as dark; and saturated: dark
        # clothes and arms are greyish)
        dark = cv2.bitwise_or(cv2.bitwise_and(self.valid, (v < 120).astype(np.uint8) * 255),
                              cv2.bitwise_and(self.valid_shaded, ((v < DARK_OF_CLOTH * cloth_v) & (hsv[..., 1] >= 120)).astype(np.uint8) * 255))
        balls, light = [], []
        # (a ball's side turned to the cloth shows its blue: only its core is measured as round)
        for cx, cy, (h, s, vv), col in self._blobs(bright, hsv, lab, 0.5, 0.6, core=0.8):
            if not intrusion[cy, cx]:
                balls.append(Detection(*self.to_cm(cx, cy), classify(h, s, vv), col))
                light.append((cx, cy))
        for cx, cy, _, col in self._blobs(dark, hsv, lab, 0.45, 0.45):
            if intrusion[cy, cx]:
                continue
            x, y = self.to_cm(cx, cy)
            if any(np.hypot(x - b.x, y - b.y) < 0.85 * BALL_D_CM for b in balls) or self._shadow(cx, cy, light):
                continue  # shadow of a light ball
            balls.append(Detection(x, y, "black", col))
        balls = self._gloves(balls, (v < 120) | (dark > 0))
        # what a ball looks like for fitting the rack: off-cloth, not the shadows under it
        # (dark with the cloth's hue; the blue balls too, but the others place the rack)
        shade = (hsv[..., 0] >= 85) & (hsv[..., 0] <= 118) & (v < DARK_OF_CLOTH * cloth_v)
        fit_mask = cv2.bitwise_and(not_cloth, (~shade).astype(np.uint8) * 255)
        packed, drop = self._clusters(img, hsv, lab, not_cloth, fit_mask, intrusion, balls)
        balls = [b for k, b in enumerate(balls) if k not in drop] + packed
        for d in balls:
            d.paint, d.white, d.tint = self._paint(img, hsv, *self.to_px(d.x, d.y))
        return FrameResult(balls, intrusion, self)

    def _paint(self, img, hsv, cx, cy):
        """The colour of the ball around (cx, cy): its most saturated part (the white number
        circle and the stripes' white left out), and how much of it is white. Only the
        pixels inside the ball count (not the cloth around it). Also the colour of its
        coloured part, when any shows (None otherwise): the stripe of a striped ball turned
        mostly white to the camera."""
        rr = max(2, int(round(self.r * 0.75)))
        y0, x0 = max(0, cy - rr), max(0, cx - rr)
        sub_hsv = hsv[y0:cy + rr + 1, x0:cx + rr + 1]
        sub_bgr = img[y0:cy + rr + 1, x0:cx + rr + 1]
        if not sub_hsv.size:
            return (0.0, 0.0, 0.0), 0.0, None
        yy, xx = np.ogrid[y0:y0 + sub_hsv.shape[0], x0:x0 + sub_hsv.shape[1]]
        inside = (yy - cy) ** 2 + (xx - cx) ** 2 <= rr * rr
        px_hsv = sub_hsv[inside].astype(int)
        px_bgr = sub_bgr[inside]
        whiteish = (px_hsv[:, 1] < 70) & (px_hsv[:, 2] > 150)
        white = float(whiteish.mean())
        # colour that is not the cloth's reflection on the ball (cyan)
        coloured = (px_hsv[:, 1] > 110) & ~((px_hsv[:, 0] >= 88) & (px_hsv[:, 0] <= 102))
        if white > 0.6 and coloured.mean() >= 0.08:  # a striped ball with the stripe aside
            pick = coloured
            white = min(white, 0.59)
        elif white > 0.6:  # the cue ball
            pick = whiteish
        else:
            sat = px_hsv[:, 1]
            pick = ~whiteish & (sat >= np.percentile(sat[~whiteish], 50))
        bgr = np.median(px_bgr[pick], axis=0)
        tint = tuple(float(c) for c in np.median(px_bgr[coloured], axis=0)) if coloured.sum() >= 3 else None
        return tuple(float(c) for c in bgr), white, tint

    def _shadow(self, cx, cy, light):
        """A dark spot right below a light ball, in the image (the lights are above the
        table and the camera looks at it from the players' side): its shadow, which is as
        dark as the blue ball. A dark ball touching a light one from straight below is
        missed for those frames."""
        for lx, ly in light:
            dx, dy = cx - lx, cy - ly
            if 0 < dy < 2.5 * self.r and abs(dx) < SHADOW_SLOPE * dy:
                return True
        return False

    # -- balls that touch each other (the rack, the clusters after a break) --------------
    def _gloves(self, balls, dark_any):
        """A dark "ball" on the cloth's edge that goes on, dark, over the rail is a black
        glove (the bridge hand): a black ball against the cushion barely crosses its line."""
        dark_any = dark_any.astype(np.uint8)
        if not any(b.cls == "black" for b in balls):
            return balls
        n, comp = cv2.connectedComponents(dark_any)
        outside = np.bincount(comp[(self.table == 0) & (dark_any > 0)], minlength=n)
        keep = []
        for b in balls:
            if b.cls == "black":
                cx, cy = self.to_px(b.x, b.y)
                if 0 <= cy < comp.shape[0] and 0 <= cx < comp.shape[1]:
                    i = comp[cy, cx]
                    if i and outside[i] > self.ball_area:
                        continue
            keep.append(b)
        return keep

    def _packed(self, hsv, lab_img, cx, cy):
        rr = max(1, int(self.r * 0.6))
        win = (slice(max(0, cy - rr), cy + rr), slice(max(0, cx - rr), cx + rr))
        h_, s_, v_ = np.median(hsv[win].reshape(-1, 3), axis=0)
        L, a_, b_ = lab_img[win].reshape(-1, 3).astype(float).mean(axis=0)
        cls = "black" if v_ < 80 and s_ < 120 else classify(h_, s_, v_)
        return Detection(*self.to_cm(cx, cy), cls, (L / 2, a_, b_), packed=True)

    def _rack(self, blob, fit_mask):
        """The 15 balls of a rack, when the patch is one: the triangle of touching balls
        (rows of 1 to 5, in table cm) that best covers it, with at least RACK_MIN_BALLS of
        its places on balls. Finding the balls one by one inside a rack puts them between
        two balls or on the shadows under the last row. Returns [(x_cm, y_cm)] or None."""
        r = self.r
        dr = max(1, int(round(0.8 * r)))
        disk = np.zeros((2 * dr + 1, 2 * dr + 1), np.float32)
        cv2.circle(disk, (dr, dr), dr, 1, -1)
        disk /= disk.sum()
        fit = cv2.filter2D((cv2.bitwise_and(fit_mask, blob * 255) > 0).astype(np.float32), -1, disk)
        cover = cv2.filter2D(blob.astype(np.float32), -1, disk)
        ys, xs = np.nonzero(blob)
        c = np.array(self.to_cm(float(xs.mean()), float(ys.mean())))
        rows = np.array([(k, j - k / 2) for k in range(5) for j in range(k + 1)], float)  # (row, across)
        # the places just around the rack, which must be cloth (else a smaller triangle
        # inside the patch would fit as well)
        ring = np.array([(k, j - k / 2) for k in range(-1, 6) for j in range(-1, k + 2)
                         if not (0 <= k <= 4 and 0 <= j <= k)], float)
        mid = rows[:, 0].mean()
        rows[:, 0] -= mid  # around the rack's centroid
        ring[:, 0] -= mid

        # the camera sees the balls' centres, 2.86 cm above the cloth: in table cm the rack
        # comes out a little stretched, more along the camera's view than across it
        def places(cands, rows=rows):  # cands (N, 5): x, y, angle, spacing along and across -> (N, 15, 2) cm
            x, y, a, s, q = (cands[:, i:i + 1] for i in range(5))
            along, across = rows[:, 0] * 0.866 * s, rows[:, 1] * q
            return np.stack([x + along * np.cos(a) - across * np.sin(a), y + along * np.sin(a) + across * np.cos(a)], -1)

        def lookup(img, pts):
            px = cv2.perspectiveTransform(pts.reshape(-1, 1, 2).astype(np.float32) * self.ppc, self.Hinv).reshape(pts.shape)
            ix, iy = np.round(px[..., 0]).astype(int), np.round(px[..., 1]).astype(int)
            ok = (ix >= 0) & (iy >= 0) & (ix < img.shape[1]) & (iy < img.shape[0])
            return np.where(ok, img[iy.clip(0, img.shape[0] - 1), ix.clip(0, img.shape[1] - 1)], 0.0)

        def best(cands):
            score = lookup(fit, places(cands)).clip(0, 1).sum(axis=1) - lookup(fit, places(cands, ring)).clip(0, 1).sum(axis=1)
            return cands[int(score.argmax())]

        D = BALL_D_CM
        grid = lambda *axes: np.array(np.meshgrid(*axes, indexing="ij")).reshape(len(axes), -1).T
        b = best(grid(c[0] + np.arange(-3, 3.01, 0.75), c[1] + np.arange(-3, 3.01, 0.75),
                      np.radians(np.concatenate([q + np.arange(-12, 13, 4) for q in (0, 90, 180, 270)])), [1.05 * D], [1.05 * D]))
        b = best(grid(b[0] + np.arange(-0.6, 0.61, 0.2), b[1] + np.arange(-0.6, 0.61, 0.2),
                      b[2] + np.radians(np.arange(-3, 3.1, 1)), D * np.arange(0.95, 1.4, 0.04), D * np.arange(0.95, 1.2, 0.04)))
        pts = places(b[None])[0]
        covered = lookup(cover, pts[None])[0]
        if (covered >= 0.75).sum() < RACK_MIN_BALLS:
            return None
        # a whole rack: all its places (the blue ones, with the cloth's hue, are not in the patch)
        return [tuple(p) for p, f in zip(pts, covered) if f >= 0.6 or (covered >= 0.75).sum() >= 13]

    def _clusters(self, img, hsv, lab_img, not_cloth, fit_mask, intrusion, found):
        """Balls inside patches of several touching balls, which the blob search above
        drops (wider than a ball, as big as a hand). Hands cross the cloth's edge; these
        patches do not. Centres come from circles of the ball's size (on the grey, the
        saturation and the brightness: neighbours differ in one or the other), then from
        the packing itself: two touching balls and a third spot, at the vertex of their
        equilateral triangle, entirely covered by balls, is a ball (the inside of a rack).
        A whole rack is fitted at once (_rack). Returns the new detections and the indexes
        of the found ones they replace."""
        mask = cv2.bitwise_and(not_cloth, self.valid_bright)
        mask = cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
        cnts, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
        cv2.drawContours(mask, cnts, -1, 255, -1)
        n, comp, stats, _ = cv2.connectedComponentsWithStats(mask)
        r = self.r
        disk_r = int(round(0.8 * r))
        disk = np.zeros((2 * disk_r + 1, 2 * disk_r + 1), np.uint8)
        cv2.circle(disk, (disk_r, disk_r), disk_r, 1, -1)
        out, drop = [], set()
        for i in range(1, n):
            x, y, w, h, area = stats[i]
            if not 3.5 * self.ball_area <= area <= 25 * self.ball_area:
                continue
            blob = (comp == i).astype(np.uint8)
            if (self.border[blob > 0] > 0).any() or (intrusion[blob > 0] > 0).mean() > 0.2:
                continue  # a hand or an arm
            if area >= RACK_MIN_AREAS * self.ball_area:
                rack = self._rack(blob, fit_mask)
                if rack is not None:
                    rack_px = [self.to_px(x_, y_) for x_, y_ in rack]
                    for k, d in enumerate(found):
                        near = min(np.hypot(d.x - x_, d.y - y_) for x_, y_ in rack)
                        # a guess between two balls, or a shadow under the rack (a whole rack:
                        # nothing dark touching it from outside is a ball)
                        if near < 0.75 * BALL_D_CM or (d.cls == "black" and (
                                self._shadow(*self.to_px(d.x, d.y), rack_px) or (len(rack) == 15 and near < 1.25 * BALL_D_CM))):
                            drop.add(k)
                    for x_, y_ in rack:
                        cx, cy = self.to_px(x_, y_)
                        out.append(self._packed(hsv, lab_img, cx, cy))
                    continue

            def filled(cx, cy):
                ix, iy = int(round(cx)), int(round(cy))
                y0, x0 = iy - disk_r, ix - disk_r
                if y0 < 0 or x0 < 0 or iy + disk_r + 1 > blob.shape[0] or ix + disk_r + 1 > blob.shape[1]:
                    return 0.0
                return float((blob[y0:iy + disk_r + 1, x0:ix + disk_r + 1] & disk).sum()) / disk.sum()

            seeds = []
            for d in found:
                px, py = self.to_px(d.x, d.y)
                if 0 <= py < blob.shape[0] and 0 <= px < blob.shape[1] and blob[py, px]:
                    seeds.append((float(px), float(py), True))
            pad = int(r)
            x0, y0 = max(0, x - pad), max(0, y - pad)
            x1, y1 = min(img.shape[1], x + w + pad), min(img.shape[0], y + h + pad)
            grey = cv2.cvtColor(img[y0:y1, x0:x1], cv2.COLOR_BGR2GRAY)
            for chan in (grey, hsv[y0:y1, x0:x1, 1], hsv[y0:y1, x0:x1, 2]):
                circles = cv2.HoughCircles(cv2.GaussianBlur(chan, (3, 3), 0), cv2.HOUGH_GRADIENT, 1, minDist=1.6 * r,
                                           param1=80, param2=12, minRadius=int(0.8 * r), maxRadius=int(1.25 * r) + 1)
                for cx, cy, _ in ([] if circles is None else circles[0]):
                    cx, cy = cx + x0, cy + y0
                    if filled(cx, cy) >= 0.9 and all(np.hypot(cx - sx, cy - sy) >= 1.6 * r for sx, sy, _ in seeds):
                        seeds.append((cx, cy, False))
            for _ in range(4):  # the packing, a few rings inwards
                added = False
                for a in range(len(seeds)):
                    for b in range(a + 1, len(seeds)):
                        (ax, ay, _), (bx, by, _) = seeds[a], seeds[b]
                        dx, dy = bx - ax, by - ay
                        dist = np.hypot(dx, dy)
                        if not 1.7 * r <= dist <= 2.3 * r:
                            continue
                        mx, my = (ax + bx) / 2, (ay + by) / 2
                        for sign in (1, -1):
                            cx, cy = mx - sign * dy * 0.866, my + sign * dx * 0.866
                            if filled(cx, cy) >= 0.95 and all(np.hypot(cx - sx, cy - sy) >= 1.6 * r for sx, sy, _ in seeds):
                                seeds.append((cx, cy, False))
                                added = True
                if not added:
                    break
            for cx, cy, known in seeds:
                if not known:
                    out.append(self._packed(hsv, lab_img, int(round(cx)), int(round(cy))))
        return out, drop

    def _intrusion(self, not_cloth, v):
        """Hands/arms/bodies: big, wide blobs over the cloth that cross its edge."""
        m = cv2.bitwise_and(not_cloth, self.table)
        m = cv2.morphologyEx(m, cv2.MORPH_OPEN, self.k_thin)  # drop the cue and thin fingers' noise
        n, lab, stats, _ = cv2.connectedComponentsWithStats(m)
        out = np.zeros_like(m)
        if n <= 1:
            return out
        dist = cv2.distanceTransform(m, cv2.DIST_L2, 5)
        touching = set(np.unique(lab[self.border > 0]))
        for i in range(1, n):
            x, y, w, h, area = stats[i]
            balls = area / self.ball_area  # size in ball areas
            if i not in touching or balls < 1.5:
                continue
            comp = lab[y:y + h, x:x + w] == i
            width = (dist[y:y + h, x:x + w] * comp).max() / self.r  # 1.0 = as wide as a ball
            big_and_wide = balls >= 3 and width >= 1.25  # arm, body, open hand
            long_and_narrow = balls / width ** 2 > 2.4  # a hand/glove reaching in; balls are round
            if big_and_wide or long_and_narrow:
                out[y:y + h, x:x + w][comp] = 255
        return cv2.dilate(out, self.k_halo) if out.any() else out

    def _blobs(self, mask, hsv, lab_img, min_frac, min_fill, core=1.0):
        mask = cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((3, 3), np.uint8))
        mask = cv2.morphologyEx(mask, cv2.MORPH_CLOSE, np.ones((5, 5), np.uint8))
        # fill holes (white number circle, reflections)
        cnts, _ = cv2.findContours(mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
        cv2.drawContours(mask, cnts, -1, 255, -1)
        n, lab, stats, _ = cv2.connectedComponentsWithStats(mask)
        dist = cv2.distanceTransform(mask, cv2.DIST_L2, 5)
        out = []
        rad = int(round(self.r * core))
        for i in range(1, n):
            x, y, w, h, area = stats[i]
            if area < 0.3 * self.ball_area or area > 6 * self.ball_area:
                continue  # noise/cue, or arm/body
            d = dist[y:y + h, x:x + w] * (lab[y:y + h, x:x + w] == i)
            if d.max() > 1.6 * self.r:
                continue  # wider than a ball: hand/arm
            # distance-map peaks are centres (splits balls that touch)
            peaks = []
            while d.max() >= min_frac * self.r:
                py, px = np.unravel_index(d.argmax(), d.shape)
                cx, cy = int(x + px), int(y + py)
                # roundness: a ball-sized disc around the peak must be mostly filled
                disk = np.zeros((2 * rad + 1, 2 * rad + 1), np.uint8)
                cv2.circle(disk, (rad, rad), rad, 1, -1)
                y0, x0 = cy - rad, cx - rad
                sub = mask[max(0, y0):cy + rad + 1, max(0, x0):cx + rad + 1] > 0
                dk = disk[max(0, -y0):max(0, -y0) + sub.shape[0], max(0, -x0):max(0, -x0) + sub.shape[1]]
                if (sub & (dk > 0)).sum() / disk.sum() >= min_fill:
                    peaks.append((cx, cy))
                cv2.circle(d, (int(px), int(py)), int(1.8 * self.r), 0, -1)
            if not peaks or len(peaks) * self.ball_area * 2.2 < area:
                continue  # far more area than the balls found: not balls
            rr = int(self.r * 0.6)
            for cx, cy in peaks:
                win = (slice(max(0, cy - rr), cy + rr), slice(max(0, cx - rr), cx + rr))
                hsv_med = np.median(hsv[win].reshape(-1, 3), axis=0)
                L, a, b = lab_img[win].reshape(-1, 3).astype(float).mean(axis=0)
                out.append((cx, cy, hsv_med, (L / 2, a, b)))
        return out
