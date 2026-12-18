# The tracker service (see tracker/README.md). Built by docker compose next to the backend.
FROM python:3.12-slim

# ffmpeg decodes YouTube's video; deno is the JavaScript runtime yt-dlp needs for YouTube
RUN apt-get update -qq && apt-get install --no-install-recommends -y ffmpeg ca-certificates && \
    rm -rf /var/lib/apt/lists/*
COPY --from=docker.io/denoland/deno:bin /deno /usr/local/bin/deno

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY pooltrack ./pooltrack

# Small images and one process: OpenCV threads would fight the parallel scan pieces
ENV OMP_NUM_THREADS=1 PYTHONUNBUFFERED=1 PORT=8000
EXPOSE 8000
USER nobody
CMD ["python", "-m", "pooltrack.server"]
