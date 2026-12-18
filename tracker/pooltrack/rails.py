"""Calls from the tracker to PoolTV's internal API (/api/internal/tracker/...)."""
import json
import logging
import time
import urllib.error
import urllib.request

log = logging.getLogger("pooltrack.rails")


class Rails:
    def __init__(self, base_url, token):
        self.base, self.token = base_url.rstrip("/"), token

    def _call(self, method, path, body=None, attempts=3):
        data = json.dumps(body, default=_jsonable).encode() if body is not None else None
        for i in range(attempts):
            req = urllib.request.Request(f"{self.base}/api/internal/tracker/{path}", data=data, method=method, headers={
                "Authorization": f"Bearer {self.token}", "Content-Type": "application/json", "Accept": "application/json"})
            try:
                with urllib.request.urlopen(req, timeout=15) as res:
                    raw = res.read()
                    return json.loads(raw) if raw else None
            except urllib.error.HTTPError as e:
                if e.code < 500:  # refused: trying again will not help
                    log.warning("%s %s: %s %s", method, path, e.code, e.read()[:300])
                    return None
                err = e
            except (urllib.error.URLError, TimeoutError, OSError) as e:
                err = e
            time.sleep(2 * (i + 1))
        log.warning("%s %s failed: %s", method, path, err)
        return None

    def watch_list(self):
        """Lives on air with calibrated tables: [{live_stream_id, youtube_video_id, tables:
        [{pool_table_id, calibration}]}]; None when PoolTV cannot be reached."""
        return self._call("GET", "watch")

    def shot(self, payload):
        return self._call("POST", "shots", payload)

    def scan_progress(self, payload):
        return self._call("POST", "scan_progress", payload, attempts=1)


def _jsonable(o):
    try:
        return float(o)
    except (TypeError, ValueError):
        return str(o)
