"""Shot start/end on a stream, one frame at a time (light mode): a live, or a stretch of
a video scanned in the shot finder."""
from .calibration import from_normalized
from .detector import Detector
from .shots import OnlineShots
from .tracking import Tracker

DEFAULT_LENGTH_WIDTH = (224.0, 112.0)  # playing area of a 8 ft table, cm


def calibration_for(calibration, size):
    """PoolTV's calibration ({corners: 4 x [x, y] in 0..1, table_cm?: [length, width]})
    for frames of `size`."""
    lw = tuple(calibration.get("table_cm") or DEFAULT_LENGTH_WIDTH)
    return from_normalized(calibration["corners"], size, lw)


class TableWatcher:
    def __init__(self, table_id, calibration, size, fps):
        self.table_id = table_id
        calib = calibration_for(calibration, size)
        self.detector = Detector(calib, hand_memory=round(0.4 * fps))
        self.tracker = Tracker(*calib["table_cm"], dt=1 / fps, history_s=3.0)
        self.shots = OnlineShots(fps)

    def feed(self, t, frame):
        """The shot that has just ended ({start, end, peak, moving_balls}), or None."""
        return self.shots.feed(t, self.tracker.update(t, self.detector.detect(frame)))

    def flush(self):
        return self.shots.flush()
