# VeriBridge API — production container (multi-arch: linux/amd64 and linux/arm64).
#
# Mirrors the former Render service exactly (Python 3.13.5, rootDir apps/api,
# `pip install -r requirements.txt`, uvicorn on $PORT with keep-alive 75, health
# path /api/v1/health) and adds the system dependencies Render's native Python
# runtime never had, so the evidence pipelines can actually run:
#   * ffmpeg + opencv-python-headless  -> video keyframes / media processing
#   * Playwright Chromium              -> website proof browser verification
# Torch is pinned to the CPU wheel index so arm64 hosts do not pull CUDA.

FROM python:3.13.5-slim-bookworm

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright \
    HF_HOME=/opt/hf-cache \
    PORT=8000

RUN apt-get update \
 && apt-get install -y --no-install-recommends ffmpeg curl ca-certificates tini \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# CPU-only torch first (sentence-transformers would otherwise pick a CUDA build).
RUN pip install torch --index-url https://download.pytorch.org/whl/cpu

COPY requirements.txt .
RUN pip install -r requirements.txt opencv-python-headless \
 && playwright install --with-deps chromium \
 && rm -rf /var/lib/apt/lists/*

# Bake the default website-similarity embedding model into the image so the
# container never needs to download weights at request time.
RUN python -c "from sentence_transformers import SentenceTransformer; SentenceTransformer('sentence-transformers/all-MiniLM-L6-v2')"

COPY app ./app
COPY scripts ./scripts

RUN useradd --create-home --uid 10001 veribridge \
 && chown -R veribridge /app /opt/hf-cache
USER veribridge

EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=3 \
  CMD curl -fsS "http://127.0.0.1:${PORT}/api/v1/health" || exit 1

ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["sh", "-c", "exec uvicorn app.main:app --host 0.0.0.0 --port ${PORT} --timeout-keep-alive 75 --no-server-header --proxy-headers --forwarded-allow-ips='*'"]
