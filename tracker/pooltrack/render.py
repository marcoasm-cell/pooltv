"""Debug and review images: per-shot top-down trajectories next to the camera view."""
import cv2
import numpy as np

from .detector import BALL_D_CM, Detector, pockets

COL = {"cue": (255, 255, 255), "white": (200, 200, 200), "black": (30, 30, 30), "red": (60, 60, 220),
       "yellow": (40, 200, 240), "other": (200, 80, 200)}
PPC = 3
RAIL = 14


def _px(x, y):
    return int(RAIL + x * PPC), int(RAIL + y * PPC)


def table_canvas(w, h):
    img = np.full((int(h * PPC) + 2 * RAIL, int(w * PPC) + 2 * RAIL, 3), (60, 45, 35), np.uint8)
    cv2.rectangle(img, _px(0, 0), _px(w, h), (150, 110, 40), -1)
    for p in pockets(w, h):
        cv2.circle(img, _px(*p), 9, (15, 15, 15), -1)
    return img


def draw_balls(canvas, balls, t_now=None):
    for b in balls:
        pts = [p for p in b["points"] if t_now is None or p[0] <= t_now]
        if not pts:
            continue
        c = COL["cue"] if b.get("cue") else COL.get(b["cls"], COL["other"])
        gaps = b.get("gaps", [])
        # split into visible runs (solid) and bridged occlusions (dotted)
        runs, cur = [], [pts[0]]
        for p, q in zip(pts, pts[1:]):
            if any(g0 <= p[0] and q[0] <= g1 for g0, g1 in gaps):
                runs.append(cur)
                _dotted(canvas, _px(p[1], p[2]), _px(q[1], q[2]), c)
                cur = [q]
            else:
                cur.append(q)
        runs.append(cur)
        for run in runs:
            if len(run) > 1:
                poly = np.array([_px(p[1], p[2]) for p in run], np.int32)
                cv2.polylines(canvas, [poly], False, (0, 0, 0), 4, cv2.LINE_AA)
                cv2.polylines(canvas, [poly], False, c, 2, cv2.LINE_AA)
        cv2.circle(canvas, _px(pts[0][1], pts[0][2]), 5, c, 1, cv2.LINE_AA)
        cv2.circle(canvas, _px(pts[-1][1], pts[-1][2]), 8, (0, 0, 0), -1, cv2.LINE_AA)
        cv2.circle(canvas, _px(pts[-1][1], pts[-1][2]), 7, c, -1, cv2.LINE_AA)
    return canvas


def _dotted(canvas, a, z, c):
    n = max(2, int(np.hypot(z[0] - a[0], z[1] - a[1]) / 8))
    for k in range(0, n, 2):
        s = (int(a[0] + (z[0] - a[0]) * k / n), int(a[1] + (z[1] - a[1]) * k / n))
        e = (int(a[0] + (z[0] - a[0]) * (k + 1) / n), int(a[1] + (z[1] - a[1]) * (k + 1) / n))
        cv2.line(canvas, s, e, c, 2, cv2.LINE_AA)


def _label(img, text):
    cv2.putText(img, text, (10, 25), 0, 0.7, (0, 0, 0), 3)
    cv2.putText(img, text, (10, 25), 0, 0.7, (255, 255, 255), 1)


def render_shots(video, calib, result, out_dir, make_video=False):
    import os
    os.makedirs(out_dir, exist_ok=True)
    w, h = result["table_cm"]
    x0, y0, x1, y1 = calib["roi"]
    cap = cv2.VideoCapture(video)
    fps = cap.get(cv2.CAP_PROP_FPS)
    for i, s in enumerate(result["shots"], 1):
        cap.set(cv2.CAP_PROP_POS_MSEC, s["start"] * 1000)
        ok, fr = cap.read()
        if not ok:
            continue
        cam = fr[y0:y1, x0:x1]
        mini = draw_balls(table_canvas(w, h), s.get("balls", []))
        k = cam.shape[0] / mini.shape[0]
        img = np.hstack([cam, cv2.resize(mini, None, fx=k, fy=k)])
        _label(img, f"#{i} {s['start']:.1f}-{s['end']:.1f}s")
        cv2.imwrite(f"{out_dir}/shot{i:03d}.jpg", img)
        if not make_video:
            continue
        cap.set(cv2.CAP_PROP_POS_MSEC, (s["start"] - 0.5) * 1000)
        vw = None
        for fi in range(int((s["end"] - s["start"] + 1.0) * fps)):
            ok, fr = cap.read()
            if not ok:
                break
            t = s["start"] - 0.5 + fi / fps
            mini = draw_balls(table_canvas(w, h), s.get("balls", []), t)
            frame = np.hstack([fr[y0:y1, x0:x1], cv2.resize(mini, None, fx=k, fy=k)])
            if vw is None:
                vw = cv2.VideoWriter(f"{out_dir}/shot{i:03d}.mp4", cv2.VideoWriter_fourcc(*"mp4v"), fps, frame.shape[1::-1])
            vw.write(frame)
        if vw:
            vw.release()


def review_page(result, out_dir, youtube_url=None, offset_s=0.0, light=None):
    """index.html to check the shots by hand: each shot's image, its time in the original
    video and a link that opens YouTube there. light: the light-mode result, to compare."""
    import html
    rows = []
    for i, s in enumerate(result["shots"], 1):
        t = offset_s + s["start"]
        stamp = f"{int(t // 60)}:{t % 60:04.1f}"
        link = f'<a href="{html.escape(youtube_url)}&t={max(0, int(t) - 2)}s" target="_blank">{stamp}</a>' if youtube_url else stamp
        balls = len(s.get("balls", []))
        in_light = ""
        if light is not None:
            hit = any(ls["start"] - 1.5 <= s["start"] <= ls["end"] + 0.5 for ls in light["shots"])
            in_light = "yes" if hit else "<b>no</b>"
        rows.append(f"<tr><td>#{i}</td><td>{link}</td><td>{s['end'] - s['start']:.1f} s</td><td>{balls}</td>"
                    f"<td>{in_light}</td><td><img src='shot{i:03d}.jpg' loading='lazy'></td>"
                    f"<td><select><option>?</option><option>real shot</option><option>false alarm</option></select></td></tr>")
    missing = ""
    if light is not None:
        extra = [ls for ls in light["shots"]
                 if not any(s["start"] - 1.5 <= ls["start"] <= s["end"] + 0.5 for s in result["shots"])]
        if extra:
            missing = "<h2>Only in light mode</h2><ul>" + "".join(
                f"<li>{int((offset_s + ls['start']) // 60)}:{(offset_s + ls['start']) % 60:04.1f}</li>" for ls in extra) + "</ul>"
    page = f"""<!DOCTYPE html><html><head><meta charset="utf-8"><title>Shots review</title>
<style>body{{font:14px system-ui;margin:24px}} td{{padding:6px;border-bottom:1px solid #ddd;vertical-align:top}}
img{{width:560px}}</style></head><body>
<h1>{len(result['shots'])} shots detected</h1>
<p>Open each link, watch the shot, and mark it. Count also the real shots the list misses.</p>
<table><tr><th></th><th>time</th><th>length</th><th>balls</th><th>light mode</th><th></th><th>verdict</th></tr>
{''.join(rows)}</table>{missing}</body></html>"""
    with open(f"{out_dir}/index.html", "w") as f:
        f.write(page)


def detection_grid(video, calib, t0, t1, n, out, cols=8):
    """Rectified frames with detections (rings) and the hand/arm mask (red tint)."""
    det = Detector(calib)
    cap = cv2.VideoCapture(video)
    r = int(BALL_D_CM / 2 * det.ppc + 6)
    tiles = []
    for t in np.linspace(t0, t1, n):
        cap.set(cv2.CAP_PROP_POS_MSEC, t * 1000)
        ok, fr = cap.read()
        if not ok:
            break
        res = det.detect(fr)
        full = np.zeros(fr.shape[:2], np.uint8)
        cx0, cy0, cx1, cy1 = det.crop
        full[cy0:cy1, cx0:cx1] = res.intrusion
        warp = det.rectify(fr)
        hand = cv2.warpPerspective(full, det.H_frame, det.size) > 0
        warp[hand] = (0.5 * warp[hand] + [0, 0, 120]).astype(np.uint8)
        for b in res.balls:
            c = (int(b.x * det.ppc), int(b.y * det.ppc))
            cv2.circle(warp, c, r, (0, 0, 0), 4)
            cv2.circle(warp, c, r, COL[b.cls], 2)
        cv2.putText(warp, f"{t:.2f}s n={len(res.balls)}", (5, 24), 0, 0.8, (0, 0, 0), 2)
        tiles.append(cv2.resize(warp, None, fx=0.5, fy=0.5))
    blank = np.zeros_like(tiles[0])
    rows = [np.hstack(tiles[i:i + cols] + [blank] * (cols - len(tiles[i:i + cols]))) for i in range(0, len(tiles), cols)]
    cv2.imwrite(out, np.vstack(rows))
