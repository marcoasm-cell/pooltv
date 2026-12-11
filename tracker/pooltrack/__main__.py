"""Command line. Run `python -m pooltrack -h`."""
import argparse
import json
import sys

import cv2
import numpy as np

from . import calibration, pipeline, render


def _pts(s):
    return [tuple(map(float, p.split(","))) for p in s.split(";")]


def cmd_calibrate(a):
    cap = cv2.VideoCapture(a.video)
    cap.set(cv2.CAP_PROP_POS_MSEC, a.at * 1000)
    ok, frame = cap.read()
    if not ok:
        sys.exit("cannot read the video")
    table = tuple(map(float, a.table.split("x")))[::-1]  # "224x112" -> (112, 224): vertical
    if a.corners:
        corners = _pts(a.corners)
        roi = calibration.roi_around(corners, frame.shape)
    else:
        if not a.roi:
            sys.exit("give --corners, or --roi to find the cloth automatically")
        x0, y0, x1, y1 = map(int, a.roi.split(","))
        corners = calibration.find_corners(frame, (x0, y0, x1, y1))
        roi = (x0, y0, x1, y1)
    calib = calibration.make_calibration(corners, roi, table)
    calibration.save(calib, a.out)
    dbg = frame.copy()
    cv2.polylines(dbg, [np.int32(calib["corners"])], True, (0, 0, 255), 2)
    cv2.rectangle(dbg, roi[:2], roi[2:], (0, 255, 255), 1)
    cv2.imwrite(a.out.rsplit(".", 1)[0] + "_corners.jpg", dbg)
    print("corners (TL, TR, BR, BL):", ";".join(f"{x:.0f},{y:.0f}" for x, y in calib["corners"]))


def cmd_track(a):
    if a.threads:
        cv2.setNumThreads(a.threads)
    calib = calibration.load(a.calib)
    res = pipeline.run(a.video, calib, fps=a.fps, scale=a.scale, start=a.start, end=a.end,
                       trajectories=not a.no_trajectories)
    with open(a.out, "w") as f:
        json.dump(res, f)
    print(json.dumps({k: v for k, v in res.items() if k != "shots"}))
    for i, s in enumerate(res["shots"], 1):
        balls = ", ".join(f"{'CUE ' if b['cue'] else ''}{b['cls']}({len(b['points'])}pts{', gaps' if b['gaps'] else ''})"
                          for b in s.get("balls", []))
        print(f"  #{i:<3} {s['start']:7.2f}-{s['end']:7.2f}s  {balls}")


def cmd_render(a):
    result = json.load(open(a.track))
    render.render_shots(a.video, calibration.load(a.calib), result, a.out, a.video_out)
    light = json.load(open(a.light)) if a.light else None
    render.review_page(result, a.out, a.youtube, a.offset, light)


def cmd_grid(a):
    render.detection_grid(a.video, calibration.load(a.calib), a.t0, a.t1, a.n, a.out)


def main():
    ap = argparse.ArgumentParser(prog="pooltrack")
    sub = ap.add_subparsers(required=True)

    c = sub.add_parser("calibrate", help="table corners -> calibration JSON")
    c.add_argument("video")
    c.add_argument("--out", required=True)
    c.add_argument("--corners", help='"x,y;x,y;x,y;x,y" in frame pixels, any order')
    c.add_argument("--roi", help='"x0,y0,x1,y1": find the cloth automatically inside this region')
    c.add_argument("--at", type=float, default=1.0, help="second of the video to use")
    c.add_argument("--table", default="224x112", help="playing area in cm, length x width")
    c.set_defaults(func=cmd_calibrate)

    t = sub.add_parser("track", help="detect shots and trajectories")
    t.add_argument("video")
    t.add_argument("--calib", required=True)
    t.add_argument("--out", required=True)
    t.add_argument("--fps", type=float, default=0, help="frames per second to process (0 = all)")
    t.add_argument("--scale", type=float, default=1.0, help="shrink frames first (0.5: 720p -> 360p)")
    t.add_argument("--start", type=float, default=0.0)
    t.add_argument("--end", type=float)
    t.add_argument("--no-trajectories", action="store_true", help="light mode: shot start/end only")
    t.add_argument("--threads", type=int, default=0, help="OpenCV threads (0 = OpenCV default)")
    t.set_defaults(func=cmd_track)

    r = sub.add_parser("render", help="one image (and optionally a video) per shot")
    r.add_argument("video")
    r.add_argument("--calib", required=True)
    r.add_argument("--track", required=True)
    r.add_argument("--out", required=True)
    r.add_argument("--video-out", action="store_true", help="also an MP4 per shot with the animated table")
    r.add_argument("--youtube", help="the video's YouTube URL, for links in the review page")
    r.add_argument("--offset", type=float, default=0.0, help="second of the YouTube video where the file starts")
    r.add_argument("--light", help="light-mode track JSON, to compare in the review page")
    r.set_defaults(func=cmd_render)

    g = sub.add_parser("grid", help="grid of rectified frames with detections, for debugging")
    g.add_argument("video")
    g.add_argument("--calib", required=True)
    g.add_argument("--out", required=True)
    g.add_argument("t0", type=float)
    g.add_argument("t1", type=float)
    g.add_argument("--n", type=int, default=16)
    g.set_defaults(func=cmd_grid)

    a = ap.parse_args()
    a.func(a)


if __name__ == "__main__":
    main()
