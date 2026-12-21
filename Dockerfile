# Base image pinned by digest, so every build starts from the same bytes
FROM python:3.11-slim@sha256:d53230baf257e695b3d3096b8bfe47bb24ebde171eb74b9d3c5164cf017849cf AS build

RUN python -m venv --without-pip /venv
COPY requirements.txt .
RUN pip --python /venv/bin/python install --no-cache-dir -r requirements.txt


FROM python:3.11-slim@sha256:d53230baf257e695b3d3096b8bfe47bb24ebde171eb74b9d3c5164cf017849cf

# The running app never installs packages, so remove pip and its bundled
# libraries. Create a fixed non-root user that Kubernetes can verify by number.
RUN python -m pip uninstall -y pip setuptools wheel \
    && useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin taskflow

WORKDIR /app
COPY --from=build /venv /venv
COPY app/ ./app/
COPY templates/ ./templates/

ENV PATH="/venv/bin:$PATH" \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1

USER 10001
EXPOSE 5000

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s \
    CMD ["python", "-c", "import urllib.request as u; u.urlopen('http://127.0.0.1:5000/health', timeout=2)"]

# One worker, because tasks live in memory: a second worker would have its own
# separate list. Threads handle concurrent requests.
CMD ["gunicorn", "--bind=0.0.0.0:5000", "--workers=1", "--threads=4", \
     "--worker-tmp-dir=/dev/shm", "--no-control-socket", \
     "--access-logfile=-", "app.main:app"]
