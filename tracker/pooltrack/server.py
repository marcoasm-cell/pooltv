"""The tracker service: an internal HTTP API for PoolTV's backend, plus the lives watcher.

    python -m pooltrack.server

Environment:
    TRACKER_TOKEN  shared secret; PoolTV sends it as "Authorization: Bearer ..." and the
                   tracker sends it back on its calls to PoolTV (required)
    RAILS_URL      PoolTV's backend, default http://localhost:3000
    PORT           default 8000
    WATCH_LIVES    1 (default) to watch the lives on air; 0 for on-demand only

Endpoints (all but /health need the token; bodies and answers are JSON unless noted):
    GET  /health                           {ok, lives: [worker state], scans: {...}}
    POST /snapshot   {video_id, at?}       image/jpeg, 720p (at: second; none: a live now)
    POST /corners    {video_id, at?, roi?} {corners: 4 x [x, y] in 0..1}
    POST /analyse    {video_id, start, end, calibration}  the shot's trajectories (blocks)
    POST /scan       {scan_id, video_id, from, to, tables: [{pool_table_id, calibration}]}
                     202; shots and progress go to PoolTV as they are found
"""
import hmac
import json
import logging
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from . import service, youtube
from .lives import Supervisor
from .rails import Rails

log = logging.getLogger("pooltrack.server")
TOKEN = os.environ.get("TRACKER_TOKEN", "")
rails = Rails(os.environ.get("RAILS_URL", "http://localhost:3000"), TOKEN)
supervisor = Supervisor(rails)
scans = {}  # scan_id -> state
scan_slots = threading.Semaphore(2)  # scans at once: each one reads 4 pieces in parallel


class BadRequest(Exception):
    pass


def need(body, *keys):
    missing = [k for k in keys if body.get(k) in (None, "")]
    if missing:
        raise BadRequest(f"missing: {', '.join(missing)}")
    return [body[k] for k in keys]


def run_scan(body):
    scan_id, video_id, t_from, t_to, tables = need(body, "scan_id", "video_id", "from", "to", "tables")
    state = scans[scan_id] = {"status": "queued", "done": 0, "total": 0, "shots": 0, "error": None, "started": time.time()}
    table_ids = [t["pool_table_id"] for t in tables]

    def progress(done, total):
        state.update(done=done, total=total)
        rails.scan_progress({"scan_id": scan_id, "pool_table_ids": table_ids, "status": "running", "done": done, "total": total})

    def found(table_id, shot):
        state["shots"] += 1
        rails.shot({"source": "lab", "scan_id": scan_id, "pool_table_id": table_id, "youtube_video_id": video_id,
                    "start_seconds": round(float(shot["start"]), 2), "end_seconds": round(float(shot["end"]), 2),
                    "moving_balls": shot["moving_balls"]})

    def work():
        with scan_slots:
            state["status"] = "running"
            rails.scan_progress({"scan_id": scan_id, "pool_table_ids": table_ids, "status": "running", "done": 0, "total": 0})
            try:
                service.scan(video_id, float(t_from), float(t_to), tables, found, progress)
                state["status"] = "done"
            except Exception as e:  # noqa: BLE001
                log.exception("scan %s", scan_id)
                state.update(status="failed", error=str(e))
            rails.scan_progress({"scan_id": scan_id, "pool_table_ids": table_ids, "status": state["status"],
                                 "done": state["done"], "total": state["total"], "shots": state["shots"], "error": state["error"]})

    threading.Thread(target=work, daemon=True, name=f"scan-{scan_id}").start()
    return {"scan_id": scan_id, "status": "queued"}


class Handler(BaseHTTPRequestHandler):
    server_version = "pooltrack"

    def log_message(self, fmt, *args):
        log.info("%s " + fmt, self.address_string(), *args)

    def _send(self, status, body, content_type="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _authorized(self):
        given = self.headers.get("Authorization", "").removeprefix("Bearer ").strip()
        return bool(TOKEN) and hmac.compare_digest(given, TOKEN)

    def do_GET(self):  # noqa: N802
        if self.path == "/health":
            return self._send(200, {"ok": True, "lives": supervisor.status(), "scans": scans})
        self._send(404, {"error": "not found"})

    def do_POST(self):  # noqa: N802
        if not self._authorized():
            return self._send(401, {"error": "bad token"})
        try:
            length = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(length) or b"{}")
            if self.path == "/snapshot":
                (video_id,) = need(body, "video_id")
                return self._send(200, service.snapshot_jpeg(video_id, body.get("at")), "image/jpeg")
            if self.path == "/corners":
                (video_id,) = need(body, "video_id")
                corners = service.suggest_corners(video_id, body.get("at"), body.get("roi") or (0, 0, 1, 1))
                return self._send(200, {"corners": corners})
            if self.path == "/analyse":
                video_id, start, end, calibration = need(body, "video_id", "start", "end", "calibration")
                return self._send(200, service.analyse(video_id, float(start), float(end), calibration))
            if self.path == "/scan":
                return self._send(202, run_scan(body))
            return self._send(404, {"error": "not found"})
        except (BadRequest, json.JSONDecodeError, ValueError, KeyError, TypeError) as e:
            return self._send(400, {"error": str(e)})
        except youtube.YoutubeError as e:
            return self._send(502, {"error": f"YouTube: {e}"})
        except Exception as e:  # noqa: BLE001
            log.exception("%s", self.path)
            return self._send(500, {"error": repr(e)})


def main():
    logging.basicConfig(level=os.environ.get("LOG_LEVEL", "INFO"), format="%(asctime)s %(name)s %(levelname)s %(message)s")
    if not TOKEN:
        raise SystemExit("TRACKER_TOKEN is not set")
    if os.environ.get("WATCH_LIVES", "1") == "1":
        supervisor.start()
    port = int(os.environ.get("PORT", "8000"))
    log.info("listening on :%d", port)
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()


if __name__ == "__main__":
    main()
