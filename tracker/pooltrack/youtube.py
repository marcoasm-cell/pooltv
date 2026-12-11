"""Reading YouTube videos and lives: yt-dlp finds the media URL, ffmpeg decodes it.

Frames come out of an ffmpeg pipe already at the size and rate asked for, so nothing is
downloaded to disk and the analysis runs while the video arrives. (OpenCV's own ffmpeg in
the pip wheel cannot verify YouTube's TLS certificates, hence the separate binary.)
"""
import os
import shutil
import subprocess
import sys
import threading
import time

import numpy as np

URL_TTL_S = 3600  # YouTube's media URLs last ~6 h; ask again well before
_urls, _lock = {}, threading.Lock()


class YoutubeError(RuntimeError):
    pass


def ffmpeg_exe():
    """FFMPEG, else ffmpeg on PATH, else the one pip installs (imageio-ffmpeg). A snap
    ffmpeg (Ubuntu) is skipped: its confinement gets in the way of reading YouTube."""
    exe = os.environ.get("FFMPEG") or shutil.which("ffmpeg")
    if exe and not os.path.realpath(exe).startswith("/snap/") and not exe.startswith("/snap/"):
        return exe
    import imageio_ffmpeg
    return imageio_ffmpeg.get_ffmpeg_exe()


def ytdlp_exe():
    """YTDLP, else the yt-dlp next to this Python (a venv run without activating it), else PATH."""
    own = os.path.join(os.path.dirname(sys.executable), "yt-dlp")
    return os.environ.get("YTDLP") or (own if os.path.exists(own) else None) or shutil.which("yt-dlp") or "yt-dlp"


def size_for(height):
    """16:9 frame size for a height (the clubs' streams are 16:9)."""
    return int(round(height * 16 / 9 / 2) * 2), int(height)


def media_url(video_id, height):
    """URL of the video at <= height. Lives give an HLS playlist, videos an MP4."""
    key = (video_id, height)
    with _lock:
        hit = _urls.get(key)
        if hit and time.time() - hit[1] < URL_TTL_S:
            return hit[0]
    fmt = f"bestvideo[height<={height}][vcodec^=avc1]/best[height<={height}]/best"
    cmd = [ytdlp_exe(), "-g", "--no-warnings", "-f", fmt, f"https://www.youtube.com/watch?v={video_id}"]
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    except subprocess.TimeoutExpired as e:
        raise YoutubeError("yt-dlp timed out") from e
    url = res.stdout.strip().splitlines()[0] if res.returncode == 0 and res.stdout.strip() else None
    if not url:
        err = res.stderr.strip().splitlines()
        raise YoutubeError(err[-1] if err else "yt-dlp found no video")
    with _lock:
        _urls[key] = (url, time.time())
    return url


def forget(video_id):
    with _lock:
        for key in [k for k in _urls if k[0] == video_id]:
            del _urls[key]


class Frames:
    """(t, frame) from a YouTube video or live, `fps` a second, at `height`p (16:9).

    start/duration: seconds of a video; t is then the second in the video. For a live
    (start=None) t is the wall-clock time the frame was read (time.time()).
    Use as a context manager, or call close(): ffmpeg is killed when done."""

    def __init__(self, video_id, height=360, fps=6, start=None, duration=None):
        self.video_id, self.fps = video_id, fps
        self.size = size_for(height)
        self.start = start
        url = media_url(video_id, height)
        w, h = self.size
        cmd = [ffmpeg_exe(), "-nostdin", "-v", "error"]
        if start is not None:
            cmd += ["-ss", f"{max(0.0, start):.3f}"]
        cmd += ["-i", url]
        if duration is not None:
            cmd += ["-t", f"{duration:.3f}"]
        cmd += ["-an", "-vf", f"fps={fps},scale={w}:{h}", "-f", "rawvideo", "-pix_fmt", "bgr24", "pipe:1"]
        self.proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=w * h * 3 * 2)
        self.frames_read = 0

    def __iter__(self):
        w, h = self.size
        n = w * h * 3
        while True:
            buf = self.proc.stdout.read(n)
            if len(buf) < n:
                break
            t = (max(0.0, self.start) + self.frames_read / self.fps) if self.start is not None else time.time()
            self.frames_read += 1
            yield t, np.frombuffer(buf, np.uint8).reshape(h, w, 3)
        self.close()
        if self.frames_read == 0:
            err = self.proc.stderr.read().decode(errors="replace").strip().splitlines() if self.proc.stderr else []
            forget(self.video_id)  # the URL may have expired
            raise YoutubeError(err[-1] if err else "no frames from the video")

    def close(self):
        if self.proc.poll() is None:
            self.proc.kill()
        self.proc.wait()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()


def snapshot(video_id, at=None, height=720):
    """One frame: second `at` of a video, or the current frame of a live (at=None)."""
    frames = Frames(video_id, height=height, fps=1 if at is None else 5, start=at, duration=None if at is None else 1.0)
    with frames:
        for _, frame in frames:
            return frame.copy()
    raise YoutubeError("no frame")
