"""Run from tracker/: python -m unittest discover tests"""
import unittest

import cv2
import numpy as np

from pooltrack import calibration
from pooltrack.detector import BALL_D_CM, Detection, Detector
from pooltrack.shots import blind_break, one_white, segment, shot_balls, smooth_points
from pooltrack.tracking import Tracker, colour_name, pocket_of, stitch

CLOTH = (255, 170, 0)  # BGR of a blue cloth (OpenCV hue ~100)
X0, Y0, X1, Y1 = 100, 20, 400, 620  # cloth rectangle: 300 x 600 px for 112 x 224 cm
PPC = (X1 - X0) / 112.0


def blank_table():
    img = np.full((640, 800, 3), (90, 90, 90), np.uint8)
    cv2.rectangle(img, (X0, Y0), (X1, Y1), CLOTH, -1)
    return img


def calib():
    return calibration.make_calibration([(X0, Y0), (X1, Y0), (X1, Y1), (X0, Y1)], (60, 0, 440, 640))


def px(x_cm, y_cm):
    return int(round(X0 + x_cm * PPC)), int(round(Y0 + y_cm * PPC))


def ball(img, x_cm, y_cm, bgr):
    cv2.circle(img, px(x_cm, y_cm), int(round(BALL_D_CM / 2 * PPC)), bgr, -1, cv2.LINE_AA)


class FakeFrame:
    """A detector.FrameResult stand-in: balls plus an occluded zone (a box in cm)."""

    def __init__(self, balls, hidden=None):
        self.balls, self.hidden = balls, hidden

    def intruded(self, x, y):
        if not self.hidden:
            return False
        x0, y0, x1, y1 = self.hidden
        return x0 <= x <= x1 and y0 <= y <= y1


class DetectorTest(unittest.TestCase):
    def test_finds_balls_and_their_positions(self):
        img = blank_table()
        ball(img, 30, 50, (240, 240, 240))
        ball(img, 80, 120, (40, 40, 220))
        ball(img, 56, 180, (20, 20, 20))
        found = Detector(calib()).detect(img).balls
        self.assertEqual(len(found), 3)
        for x, y in [(30, 50), (80, 120), (56, 180)]:
            d = min(np.hypot(b.x - x, b.y - y) for b in found)
            self.assertLess(d, 1.0, f"ball at {x},{y} found {d:.1f} cm away")
        self.assertEqual(sorted(b.cls for b in found), ["black", "red", "white"])

    def test_hand_is_not_a_ball_and_hides_the_ball_it_holds(self):
        img = blank_table()
        # an arm reaching in over the left cushion, ending in a hand at x ~ 25 cm
        cv2.rectangle(img, (0, px(0, 95)[1]), px(18, 112), (120, 160, 210), -1)
        cv2.circle(img, px(20, 103), int(5 * PPC), (120, 160, 210), -1)
        ball(img, 27, 104, (240, 240, 240))  # held by the hand
        ball(img, 80, 40, (240, 240, 240))  # far away
        found = Detector(calib()).detect(img).balls
        self.assertEqual(len(found), 1)
        self.assertLess(np.hypot(found[0].x - 80, found[0].y - 40), 1.0)

    def test_shape_of_what_covers_the_table(self):
        img = blank_table()
        # an arm over the left cushion: on the cloth from x = 0 to 18 cm, y = 95 to 112 cm
        cv2.rectangle(img, (0, px(0, 95)[1]), px(18, 112), (120, 160, 210), -1)
        shapes = Detector(calib()).detect(img).shapes()
        self.assertEqual(len(shapes), 1)
        xs, ys = zip(*shapes[0])
        # (the mask is dilated: a few cm larger than the arm)
        self.assertLess(min(xs), 2)
        self.assertTrue(18 <= max(xs) <= 28, max(xs))
        self.assertTrue(85 <= min(ys) <= 95 and 112 <= max(ys) <= 122, (min(ys), max(ys)))

    def test_cue_stick_is_not_a_ball(self):
        img = blank_table()
        cv2.line(img, (20, 600), px(50, 100), (60, 90, 150), 4)
        self.assertEqual(Detector(calib()).detect(img).balls, [])


class TrackingTest(unittest.TestCase):
    def test_bounces_off_the_cushion(self):
        trk = Tracker(112, 224, 1 / 30)
        trk.update(0.0, FakeFrame([Detection(10, 100, "white")]))
        tr = trk.active[0]
        tr.vel = np.array([-100.0, 0.0])
        # 10 cm to the left: the centre reaches the cushion (x = radius 2.86) after 7.14 cm
        # and comes back 2.86 cm
        p, v = trk.predict(tr, 0.1)
        self.assertAlmostEqual(p[0], 2 * 2.86, places=1)
        self.assertGreater(v[0], 0)

    def test_ball_hidden_by_a_player_keeps_its_identity(self):
        trk = Tracker(112, 224, 1 / 30)
        hide = (0, 80, 112, 120)  # a player's head over y = 80..120 cm
        for i in range(90):
            t = i / 30
            y = 20 + 60 * t  # 60 cm/s down the table
            visible = not (80 <= y <= 120)
            trk.update(t, FakeFrame([Detection(50, y, "white", (125, 126, 130))] if visible else [], hide))
        tracks, gaps = stitch(trk.all_tracks(), 112, 224)
        self.assertEqual(len(tracks), 1, "one ball, one track")
        self.assertLess(tracks[0].start, 0.1)
        self.assertGreater(tracks[0].end, 2.9)
        # the stretch it was hidden is known as covered (by a player)
        self.assertEqual(len(tracks[0].covered), 1)
        a, b = tracks[0].covered[0]
        self.assertAlmostEqual(a, 1.0, delta=0.1)
        self.assertAlmostEqual(b, 5 / 3, delta=0.1)

    def test_collision_keeps_each_ball_on_its_own_track(self):
        """The cue ball stops dead on the object ball, which goes on: identities must not swap."""
        trk = Tracker(112, 224, 1 / 30)
        white, red = (125, 126, 130), (105, 152, 136)
        for i in range(60):
            t = i / 30
            if t < 1:
                cue, obj = (50, 150 - 30 * t), (50, 114.3)  # cue rolls up to the object ball
            else:
                cue, obj = (50, 120), (50, 114.3 - 60 * (t - 1))
            trk.update(t, FakeFrame([Detection(*cue, "white", white), Detection(*obj, "red", red)]))
        for tr in trk.all_tracks():
            if len(tr.pts) > 30:
                ends_low = tr.pts[-1][2] > 118
                self.assertEqual(colour_name(tr.colour), "white" if ends_low else "red")

    def test_colour_names(self):
        self.assertEqual(colour_name((125, 126, 134)), "white")
        self.assertEqual(colour_name((105, 152, 136)), "red")
        self.assertEqual(colour_name((105, 148, 148)), "yellow")
        self.assertEqual(colour_name((12, 132, 113)), "black")


class ShotsTest(unittest.TestCase):
    def test_a_shot_from_rest(self):
        log = []
        for i in range(120):
            t = i / 30
            moving = 1.0 <= t < 2.5
            log.append((t, {1: (80.0 if moving else 0.0, moving)}))
        shots = segment(log, 30)
        self.assertEqual(len(shots), 1)
        self.assertAlmostEqual(shots[0][0], 1.0, delta=0.1)
        self.assertAlmostEqual(shots[0][1], 2.5, delta=0.1)

    def test_a_ball_put_down_by_hand_is_not_a_shot(self):
        # slow, and not from rest
        log = [(i / 30, {1: (25.0 if i < 20 else 0.0, False)}) for i in range(60)]
        self.assertEqual(segment(log, 30), [])

    def test_cue_ball_is_the_first_to_move(self):
        trk = Tracker(112, 224, 1 / 30)
        for i in range(90):
            t = i / 30
            cue = (50, 150 - 40 * max(0, t - 1))
            obj = (50, 100 - 40 * max(0, t - 2))
            trk.update(t, FakeFrame([Detection(*cue, "white", (125, 126, 130)), Detection(*obj, "red", (105, 152, 136))]))
        balls = shot_balls(trk.all_tracks(), {}, 1.0, 3.0, 30)
        cue = [b for b in balls if b["cue"]]
        self.assertEqual(len(cue), 1)
        self.assertGreater(cue[0]["points"][0][2], 140)



class SmoothingTest(unittest.TestCase):
    def test_jitter_goes_the_bounce_stays(self):
        rng = np.random.default_rng(1)
        pts = []
        for i in range(90):  # still 0.5 s, then 100 cm/s to the cushion at x=100, and back
            t = i / 30
            x = 50.0 if t < 0.5 else 50 + 100 * (t - 0.5)
            if x > 100:
                x = 200 - x
            pts.append((t, x + rng.normal(0, 0.6), 40 + rng.normal(0, 0.6)))
        pts.insert(40, (pts[39][0] + 0.001, pts[39][1] + 15, 55.0))  # a wrong detection
        out = np.array(smooth_points(pts))
        self.assertEqual(len(out), 90, "the wrong detection is dropped")
        jitter = lambda p: np.hypot(*np.diff(p[:, 1:], 2, axis=0).T).mean()
        self.assertLess(jitter(out), 0.5 * jitter(np.array([p for k, p in enumerate(pts) if k != 40])))
        self.assertTrue(np.allclose(out[:10, 1:], out[0, 1:]), "at rest it stays put")
        self.assertGreater(out[:, 1].max(), 98.5, "the bounce is not rounded off")


class PottedTest(unittest.TestCase):
    def path(self, speed, until_x):  # along the top cushion of a 224 x 112 table to (224, 0)
        return [(i / 30, 150 + speed * i / 30, 3.0) for i in range(60) if 150 + speed * i / 30 <= until_x]

    def test_into_the_pocket(self):
        self.assertEqual(pocket_of(self.path(120, 212), 224, 112), (224, 0))

    def test_stopped_at_the_jaws_or_taken_by_a_hand(self):
        self.assertIsNone(pocket_of(self.path(10, 212), 224, 112), "too slow: it stopped there")
        self.assertIsNone(pocket_of(self.path(120, 212), 224, 112, hand=True))
        self.assertIsNone(pocket_of(self.path(120, 190), 224, 112), "too far from the pocket")


class BreakTest(unittest.TestCase):
    def test_tangled_moment_is_left_out(self):
        cue = {"id": 0, "cue": True, "onset": 1.0, "points": [[1.0 + i / 30, 20 + i * 2, 56] for i in range(60)]}
        rack = [{"id": k + 1, "cue": False, "onset": 1.4 + k / 100, "points": [[1.0 + i / 30, 160, 50 + k] for i in range(60)]}
                for k in range(5)]
        balls = [cue] + rack
        blind_break(balls, cue)
        for b in balls:
            self.assertEqual(b["blind"], [1.4, 1.9])
            self.assertFalse([p for p in b["points"][:-1] if 1.4 < p[0] < 1.9])
            if not b.get("approach"):
                self.assertEqual(b["points"][-1][0], 1.0 + 59 / 30, "the last point (a pocket) stays")
        # the cue ball's way to the rack is its own white ball; after the contact its track is any ball
        approach = balls[-1]
        self.assertTrue(approach["approach"] and approach["cue"])
        self.assertLessEqual(approach["points"][-1][0], 1.9)
        self.assertAlmostEqual(approach["points"][-1][1], 160 - 5.7, delta=0.2, msg="it ends touching the rack")
        self.assertFalse(cue["cue"])
        self.assertGreaterEqual(cue["points"][0][0], 1.9)

    def test_one_white(self):
        balls = [{"white": 0.9, "rgb": "#eeeeee", "striped": False, "tint": None},
                 {"white": 0.7, "rgb": "#eeeeee", "striped": False, "tint": "#d0a020"}]
        one_white(balls)
        self.assertFalse(balls[0]["striped"])
        self.assertEqual((balls[1]["striped"], balls[1]["rgb"]), (True, "#d0a020"))


if __name__ == "__main__":
    unittest.main()
