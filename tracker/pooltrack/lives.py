"""Watching the clubs' lives in light mode: shot start/end as they happen, sent to PoolTV.

The supervisor asks PoolTV every WATCH_EVERY_S which lives are on air with calibrated
tables, and keeps one worker per live: a live showing two tables is read once.
"""
import hashlib
import json
import logging
import threading
import time
from datetime import datetime, timezone

from . import youtube
from .watch import TableWatcher

log = logging.getLogger("pooltrack.lives")
WATCH_EVERY_S = 30
RETRY_S = 20
HEIGHT, FPS = 360, 6


def iso(t):
    return datetime.fromtimestamp(t, timezone.utc).isoformat(timespec="milliseconds")


class LiveWorker(threading.Thread):
    def __init__(self, live, rails):
        super().__init__(daemon=True, name=f"live-{live['live_stream_id']}")
        self.live, self.rails = live, rails
        self.stopping = threading.Event()
        self.state = {"live_stream_id": live["live_stream_id"], "video_id": live["youtube_video_id"],
                      "tables": [t["pool_table_id"] for t in live["tables"]], "status": "starting",
                      "frames": 0, "shots": 0, "last_frame_at": None, "error": None}

    def stop(self):
        self.stopping.set()

    def run(self):
        while not self.stopping.is_set():
            try:
                self._read()
            except youtube.YoutubeError as e:
                self.state.update(status="retrying", error=str(e))
                log.warning("live %s: %s", self.live["live_stream_id"], e)
            except Exception as e:  # noqa: BLE001 - a worker must not die
                self.state.update(status="retrying", error=repr(e))
                log.exception("live %s", self.live["live_stream_id"])
            self.stopping.wait(RETRY_S)

    def _read(self):
        with youtube.Frames(self.live["youtube_video_id"], HEIGHT, FPS) as frames:
            watchers = [TableWatcher(t["pool_table_id"], t["calibration"], frames.size, FPS) for t in self.live["tables"]]
            self.state.update(status="watching", error=None)
            for t, frame in frames:
                if self.stopping.is_set():
                    return
                self.state["frames"] += 1
                self.state["last_frame_at"] = iso(t)
                for w in watchers:
                    shot = w.feed(t, frame)
                    if shot:
                        self._send(w.table_id, shot)
        self.state["status"] = "ended"

    def _send(self, table_id, shot):
        self.state["shots"] += 1
        self.rails.shot({
            "source": "live", "pool_table_id": table_id, "live_stream_id": self.live["live_stream_id"],
            "seen_from": iso(shot["start"]), "seen_to": iso(shot["end"]), "moving_balls": shot["moving_balls"],
        })


def _key(live):
    return hashlib.sha1(json.dumps(live, sort_keys=True).encode()).hexdigest()


class Supervisor(threading.Thread):
    def __init__(self, rails):
        super().__init__(daemon=True, name="lives")
        self.rails, self.workers = rails, {}  # key -> worker

    def run(self):
        while True:
            try:
                self.sync()
            except Exception:  # noqa: BLE001
                log.exception("watch list")
            time.sleep(WATCH_EVERY_S)

    def sync(self):
        wanted = self.rails.watch_list()
        if wanted is None:
            return  # PoolTV unreachable: keep what runs
        wanted = {_key(live): live for live in wanted}
        for key in [k for k in self.workers if k not in wanted]:
            self.workers.pop(key).stop()  # ended, or its tables/calibration changed
        for key, live in wanted.items():
            if key not in self.workers or not self.workers[key].is_alive():
                self.workers[key] = LiveWorker(live, self.rails)
                self.workers[key].start()

    def status(self):
        return [w.state for w in self.workers.values()]
