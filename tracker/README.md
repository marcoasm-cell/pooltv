# tracker: shot detection and ball trajectories

Finds the shots in a table's video and the path of every ball that moved, in table
centimetres, for the "Hawk-Eye" view in the VAR section. Classical computer vision
(OpenCV), no GPU, no model. It is **not wired into PoolTV yet**: phase 0 is about
checking that it works on the clubs' real cameras.

```
pooltrack/
  calibration.py  4 corners of the cloth -> homography (pixels -> cm)
  detector.py     balls per frame, plus a mask of hands/arms/bodies over the cloth
  tracking.py     frame-to-frame tracking with cushion bounces; stitches tracks split by occlusion
  shots.py        shot start/end; the balls of each shot; which one is the cue ball
  pipeline.py     runs all of it over a file or stream
  render.py       review images/videos and an HTML page to check the shots by hand
scripts/check_youtube.sh   can the production server read YouTube? (see below)
tests/                     unit tests on synthetic frames
```

## Setup

```sh
cd tracker
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
.venv/bin/python -m unittest discover tests
```

## Trying it on a video

```sh
PY=.venv/bin/python
FFMPEG=$($PY -c "import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())")
URL="https://www.youtube.com/watch?v=QWKH9s4dIPo"

# 1. a piece of the video (720p is the best YouTube keeps for these streams)
.venv/bin/yt-dlp --ffmpeg-location "$FFMPEG" -f 136 --download-sections "*12:30-27:30" -o out/clip.mp4 "$URL"

# 2. calibrate each table once. --roi finds the cloth by colour inside that region of the
#    frame (the stream shows two tables side by side); or give --corners "x,y;x,y;x,y;x,y".
#    Check out/mesa1_corners.jpg.
$PY -m pooltrack calibrate out/clip.mp4 --roi 0,55,625,690 --out out/mesa1.json
$PY -m pooltrack calibrate out/clip.mp4 --roi 640,55,1258,690 --out out/mesa2.json

# 3. shots and trajectories (on-demand mode), and the light mode used during a live
$PY -m pooltrack track out/clip.mp4 --calib out/mesa1.json --out out/m1.json
$PY -m pooltrack track out/clip.mp4 --calib out/mesa1.json --out out/m1_light.json \
    --fps 6 --scale 0.5 --no-trajectories

# 4. review: one image (and MP4) per shot, and out/m1/index.html with YouTube links
#    (--offset: where the file starts in the YouTube video, 12:30 = 750 s)
$PY -m pooltrack render out/clip.mp4 --calib out/mesa1.json --track out/m1.json --out out/m1 \
    --video-out --youtube "$URL" --offset 750 --light out/m1_light.json

# debugging: rectified frames with the detections and the hand mask (red)
$PY -m pooltrack grid out/clip.mp4 --calib out/mesa1.json --out out/grid.jpg 35 40
```

Output of `track` (`shots[].balls[].points` is what the mini-table draws):

```json
{"fps_processed": 30.0, "cpu_s": 22.0, "video_s": 60.0, "table_cm": [112, 224],
 "shots": [{"start": 35.77, "end": 40.63,
            "balls": [{"id": 37, "cls": "white", "cue": true,
                       "points": [[35.8, 53.8, 220.7], [35.83, 53.8, 218.9], "..."],
                       "gaps": [[36.9, 37.2]]}]}]}
```

`points` are `[second, x_cm, y_cm]` from the top-left pocket, long side vertical as on
camera. `gaps` are stretches where the ball was hidden (a player's head) and the path
was bridged; draw them dotted.

## The service (phase 1)

`python -m pooltrack.server` is the `tracker` service of docker compose. It has no public
port: only the backend calls it, and it calls the backend back. Both sides share one key.

| Variable | Where | What |
|---|---|---|
| `TRACKER_TOKEN` | `.env` (both services) | shared key; without it ball tracking is off (the backend answers 502) |
| `TRACKER_WATCH_LIVES` | `.env` | `1` (default): follow the lives on air whose tables are calibrated; `0`: only on demand |
| `TRACKER_LATENCY_SECONDS` | backend | seconds the tracker's picture of a live is behind, on top of the live's start (to tune in the pilot) |
| `RAILS_URL`, `PORT` | tracker | `http://backend:3000`, `8000` in compose |

Generate the key once on the server: `echo "TRACKER_TOKEN=$(openssl rand -hex 32)" >> .env`.

What it does:

- **Lives**: every 30 s it asks `GET /api/internal/tracker/watch` which lives are on air with
  calibrated tables. It reads each one at 360p, 6 fps (light mode, ~7 % of a core per table)
  and reports each shot's start/end (`POST /api/internal/tracker/shots`). The backend turns them
  into `match_shots`, and hides the ones between a rack won and the next break.
- **On demand** (backend → tracker, Bearer key): `POST /snapshot` (a JPEG frame), `POST /corners`
  (the cloth found in a frame), `POST /analyse` (one shot at 720p/30 fps, ~7 s, the balls' paths),
  `POST /scan` (the shot finder on a stretch of a recorded video, in parallel pieces; shots and
  progress come back to `/api/internal/tracker/shots` and `/scan_progress`).

In the app: each table's page has a *Calibration* section (4 corners of the cloth on a frame of
the live), and **Tables → Shot lab** (`/tables/tracker`) tries the whole thing on a recorded
video: scan a stretch, list the shots, analyse them, and watch the trajectories on a mini-table
that follows the YouTube player.

Running it locally next to `bin/rails server`:

```sh
export TRACKER_TOKEN=dev-key
# backend: TRACKER_URL=http://localhost:8000 TRACKER_TOKEN=dev-key bin/rails server
cd tracker && RAILS_URL=http://localhost:3000 WATCH_LIVES=0 .venv/bin/python -m pooltrack.server
```

ffmpeg must be on PATH (or `FFMPEG=/path/to/ffmpeg`), and yt-dlp in the venv.

## How it works

- **Balls** are found in the camera image (in the rectified image a sphere is stretched),
  as round blobs off the blue cloth: bright ones on one mask, the black ball on a dark
  mask (shadows next to a bright ball are discarded). Only the centre goes through the
  homography.
- **Hands and arms**: big blobs over the cloth that cross its edge (an arm always does),
  or long narrow ones (a glove). A ball inside that zone, or 3 cm around it, or where a
  hand was in the last 0.4 s, is ignored: putting the cue ball down by hand is not a shot.
  The cue is thin and is filtered out, so a ball next to the cue tip is still seen.
- **Tracking**: constant velocity with bounces on the cushions; a second, wider pass for
  the cue ball leaving its spot on a hard shot; a colour signature per ball (Lab) so two
  balls that touch do not swap. Tracks broken by an occlusion are joined afterwards.
- **Shots** start when a ball that was at rest for 0.5 s moves (or any ball goes over
  60 cm/s, e.g. the cue ball coming out from under the bridge hand), and end when
  everything has been still for 0.75 s. The start is moved back to the moment the first
  ball began rolling. Movements under 15 cm (or a lone ball under 25 cm) are dropped.

## Phase 0 results (CP Vila Nova, 15 min, both tables, 2026-12-09)

Video QWKH9s4dIPo, 12:30-27:30, 720p 30 fps. Shots checked by eye from the review images;
missed shots still need someone to count them in the video.

| | Table 1 | Table 2 |
|---|---|---|
| Shots detected (on-demand mode) | 50 | 54 |
| False alarms | ~14 | ~10 |
| ... of which between games (collecting balls, racking) | ~13 | ~9 |
| Shots detected in light mode | 42 | 40 |

During play almost every detection is a real shot and the paths look right; the cue ball
is marked correctly in most. The false alarms come from collecting the balls and racking
between games: hands everywhere, balls rolled to the rack. PoolTV already knows when a
game ends (the scoring), so shots between "game over" and the next break can be skipped.

Cost, one thread, decoding included:

| | CPU |
|---|---|
| Light mode (360p, 6 fps), per table | ~7 % of a core (decoding 3 %, detection 4 %) |
| Light mode, a camera with 2 tables | ~11 % (decoding shared) |
| On-demand (720p, 30 fps) | ~0.8 s per second of video: ~5 s for a 6 s shot |
| Downloading a 10 s piece from YouTube | 8-10 s (15 min took 7.5 min) |

## Known limits

- Tuned on one club (CP Vila Nova): blue cloth, cameras almost above the tables.
  Other cloth colours need the range in `detector.cloth_mask`.
- Colour names (`cls`) are rough: striped balls are mostly white. The cue ball is told
  apart by being the first to move (`cue: true`). Knowing each ball's number needs a
  model (phase 2).
- A ball hidden for long under a player is bridged with a straight dotted line.
- On-demand analysis costs ~0.8 s of CPU per second of 720p video per table.

## Can the production server read YouTube?

YouTube blocks yt-dlp from many datacenter IPs. Run this on the production server; it
uses a throwaway container, so nothing is installed on the host:

```sh
cd pool-tv
docker run --rm -v "$PWD/tracker/scripts:/s:ro" python:3.12-slim \
  bash /s/check_youtube.sh "https://www.youtube.com/watch?v=QWKH9s4dIPo" "<URL of a live on air>" 10
```

It checks the formats, downloads three 10 s pieces (timing each), and reads the live at
360p for 10 minutes. Run it a few times on different days: blocks come and go.
