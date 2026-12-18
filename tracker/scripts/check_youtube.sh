#!/usr/bin/env bash
# Can this server read YouTube videos and lives (yt-dlp), or does YouTube block it?
#
# Run it ON THE PRODUCTION SERVER, inside a throwaway container (nothing is installed on the host):
#
#   cd pool-tv
#   docker run --rm -v "$PWD/tracker/scripts:/s:ro" python:3.12-slim \
#     bash /s/check_youtube.sh VIDEO_URL [LIVE_URL] [LIVE_MINUTES]
#
#   VIDEO_URL     a finished video (VOD) of a club, e.g. https://www.youtube.com/watch?v=QWKH9s4dIPo
#   LIVE_URL      optional: a live that is on air now (a club's live, or any public live)
#   LIVE_MINUTES  optional: how long to read the live, default 10
#
# It prints a summary at the end. Repeat it on a few days/times: blocks come and go.
set -u

VIDEO_URL=${1:?usage: check_youtube.sh VIDEO_URL [LIVE_URL] [LIVE_MINUTES]}
LIVE_URL=${2:-}
LIVE_MINUTES=${3:-10}
WORK=$(mktemp -d)
LOG=$WORK/log.txt
declare -a SUMMARY

say() { echo; echo "== $*"; }
result() { SUMMARY+=("$1"); echo "$1"; }

say "Installing yt-dlp and ffmpeg in the container"
pip install -q --root-user-action=ignore yt-dlp imageio-ffmpeg >/dev/null 2>&1 || { echo "pip install failed"; exit 1; }
FFMPEG=$(python -c "import imageio_ffmpeg; print(imageio_ffmpeg.get_ffmpeg_exe())")
echo "yt-dlp $(yt-dlp --version)"

blocked() { grep -qiE "sign in to confirm|not a bot|HTTP Error 429|HTTP Error 403" "$LOG"; }

# 1. Video metadata and formats ------------------------------------------------------
say "1. Formats of the video"
if yt-dlp -F "$VIDEO_URL" >"$LOG" 2>&1; then
  grep -E "^(136|135|134|22|18|95|94|93) " "$LOG" || tail -5 "$LOG"
  result "1. formats: OK"
else
  tail -5 "$LOG"
  if blocked; then result "1. formats: BLOCKED by YouTube"; else result "1. formats: FAILED (see above)"; fi
fi

# 2. Download three 10 s pieces, as the on-demand analysis would ----------------------
say "2. Downloading 10 s pieces at <=720p"
ok=0
for start in 60 600 1200; do
  end=$((start + 10))
  out=$WORK/piece_$start.mp4
  t0=$(date +%s.%N)
  if yt-dlp -q --no-warnings --ffmpeg-location "$FFMPEG" \
      -f "bestvideo[height<=720][ext=mp4]/best[height<=720]" \
      --download-sections "*$start-$end" -o "$out" "$VIDEO_URL" >"$LOG" 2>&1 && [ -s "$out" ]; then
    secs=$(python -c "print(f'{$(date +%s.%N) - $t0:.1f}')")
    size=$(du -k "$out" | cut -f1)
    echo "  ${start}s-${end}s: ${secs} s to download, ${size} KB"
    ok=$((ok + 1))
  else
    echo "  ${start}s-${end}s: FAILED"; tail -3 "$LOG"
    blocked && echo "  (YouTube is blocking this server)"
  fi
done
result "2. 10 s pieces: $ok/3 downloaded"

# 3. Read a live for a while, as the continuous detection would ----------------------
if [ -n "$LIVE_URL" ]; then
  say "3. Reading the live at 360p for $LIVE_MINUTES min"
  if STREAM=$(yt-dlp -g -f "best[height<=360]/worst" "$LIVE_URL" 2>"$LOG"); then
    t0=$(date +%s)
    "$FFMPEG" -hide_banner -loglevel error -i "$STREAM" -t $((LIVE_MINUTES * 60)) \
      -vf fps=6 -f null - 2>"$WORK/ffmpeg.txt"
    read_s=$(( $(date +%s) - t0 ))
    errors=$(wc -l <"$WORK/ffmpeg.txt")
    echo "  read for ${read_s} s (wanted $((LIVE_MINUTES * 60)) s), ffmpeg error lines: $errors"
    head -5 "$WORK/ffmpeg.txt"
    if [ "$read_s" -ge $((LIVE_MINUTES * 60 - 30)) ]; then
      result "3. live: OK, read for $((read_s / 60)) min"
    else
      result "3. live: STOPPED after ${read_s} s"
    fi
  else
    tail -5 "$LOG"
    if blocked; then result "3. live: BLOCKED by YouTube"; else result "3. live: FAILED to get the stream URL"; fi
  fi
else
  result "3. live: skipped (no LIVE_URL)"
fi

say "Summary ($(date -u +%Y-%m-%dT%H:%MZ))"
printf '%s\n' "${SUMMARY[@]}"
rm -rf "$WORK"
