# hadolint ignore=DL3006
# Stub: Multi-stage optional. Use non-root user in production.
FROM python:3.12-slim AS builder

WORKDIR /build
COPY requirements.txt .
RUN pip install --no-cache-dir --upgrade pip==24.0 \
 && pip install --no-cache-dir --prefix=/install -r requirements.txt

FROM python:3.12-slim AS runtime

RUN groupadd --gid 1001 appgroup \
 && useradd --uid 1001 --gid appgroup --no-create-home appuser

WORKDIR /app
COPY --from=builder /install /usr/local
COPY main.py .

USER appuser
EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD python -c \
  "import urllib.request,sys; urllib.request.urlopen('http://localhost:8080/health',timeout=4); sys.exit(0)"

CMD ["gunicorn", "main:app", "--bind", "0.0.0.0:8080", "--workers", "2", "--timeout", "30"]
