	# Stage 1: Builder - install pinned Python dependencies into an isolated prefix
FROM python:3.12-alpine3.22 AS builder

WORKDIR /build

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

COPY requirements.txt .
# All pinned deps ship musllinux wheels, so no compiler toolchain is needed.
# (The previous apk pins - gcc/musl-dev/libffi-dev=x.y.z-rN - broke once Alpine
# rotated those package revisions out of the mirror.)
RUN pip install --only-binary=:all: --prefix=/install -r requirements.txt

# Stage 2: Runtime - minimal Alpine base running as non-root user
FROM python:3.12-alpine3.22 AS runtime

ARG APP_VERSION=dev

WORKDIR /app

ENV APP_VERSION=${APP_VERSION} \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PATH="/install/bin:$PATH" \
    PYTHONPATH="/install/lib/python3.12/site-packages"

RUN apk upgrade --no-cache && \
    addgroup -g 10001 -S appgroup && \
    adduser -u 10001 -S appuser -G appgroup

COPY --from=builder --chown=appuser:appgroup /install /install
COPY --chown=appuser:appgroup main.py migrate.py /app/

USER 10001:10001

EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=5s --start-period=10s --retries=3 \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3).read()"]

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
