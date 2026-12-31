# ---- Stage 1: Build Frontend ----
FROM node:26-alpine@sha256:5f34ae846dc28d3666d2929d94301a3cf79ca946c36f467525ee869dfb171e33 AS frontend-builder

RUN apk upgrade --no-cache

WORKDIR /app/frontend

COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci --no-audit --no-fund

COPY frontend/ ./
RUN npm run build

# ---- Stage 2: Build Backend Virtualenv ----
FROM python:3.15-alpine@sha256:13776e2caf0d34b5e76aedb7cec8682d4912b694e2cfda15ec7391124c1d211b AS backend-builder

# hadolint ignore=DL3018
RUN apk upgrade --no-cache && \
    apk add --no-cache build-base libffi-dev

WORKDIR /app

COPY --from=ghcr.io/astral-sh/uv:0.13.6@sha256:af22a52f5eafef3d78e551599d405c02df61919d18028f0cea8eda93bc9986d0 /uv /usr/local/bin/uv

COPY backend/pyproject.toml backend/uv.lock ./
RUN uv sync --frozen --no-dev --no-install-project

COPY backend/app ./app
RUN uv sync --frozen --no-dev

# ---- Stage 3: Minimal Hardened Python Runtime ----
FROM python:3.15-alpine@sha256:13776e2caf0d34b5e76aedb7cec8682d4912b694e2cfda15ec7391124c1d211b AS runtime

# Patch Alpine packages and remove unused base pip/setuptools so no packaging
# tool CVEs ship in the runtime image.
RUN apk upgrade --no-cache && \
    python -m pip uninstall -y setuptools pip || true && \
    addgroup -g 1000 -S pomotrack && \
    adduser -u 1000 -S -G pomotrack -h /home/pomotrack -s /sbin/nologin pomotrack && \
    mkdir -p /app /data && \
    chown -R 1000:1000 /app /data

LABEL org.opencontainers.image.source="https://github.com/anderskeis/pomotrack" \
      dk.merloch.app="pomotrack"

WORKDIR /app

COPY --from=backend-builder --chown=1000:1000 /app/.venv ./.venv
COPY --from=backend-builder --chown=1000:1000 /app/app ./app
COPY --from=frontend-builder --chown=1000:1000 /app/frontend/dist ./static

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

USER 1000:1000

EXPOSE 7070

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:7070/api/health', timeout=4)"]

CMD [".venv/bin/uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "7070"]
