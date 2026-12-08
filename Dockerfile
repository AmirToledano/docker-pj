# --- Step 1: Dockerfile for the Python app ---
#
# Base image: "slim" variant = much smaller than the full python image,
# fewer packages = smaller attack surface and faster pulls/pushes later
# (relevant in step 2 when we push this to Docker Hub).
FROM python:3.12-slim

# Install the latest security fixes for the base image's OS packages.
# Jenkins blocks the push when Trivy finds a HIGH/CRITICAL vulnerability
# that already has a fix, so the image must include those fixes.
RUN apt-get update \
 && apt-get upgrade -y --no-install-recommends \
 && rm -rf /var/lib/apt/lists/*

# Everything from here on happens inside /app in the image's filesystem.
WORKDIR /app

# Copy ONLY requirements.txt first, then install dependencies, and only
# AFTER that copy the rest of the source code. Docker caches each layer:
# if you later change app.py but not requirements.txt, Docker reuses the
# cached "pip install" layer instead of re-downloading Flask every build.
COPY requirements.txt .
# After the app's dependencies are installed, remove pip itself: the running
# app never needs a package manager, and pip ships an old vendored copy of
# setuptools (70.3.0, CVE-2025-47273) that Trivy's image scan flags as HIGH.
# No package manager in the runtime image = smaller attack surface.
RUN pip install --no-cache-dir -r requirements.txt \
 && pip uninstall -y pip

# Now copy the actual application code.
COPY app.py .

# Documentation for humans and tools (like `docker inspect`) about which
# port the app listens on. It does NOT actually publish the port - that
# still happens with `docker run -p` or a Kubernetes Service.
EXPOSE 8080

# Run as a non-root user inside the container. If an attacker ever
# breaks out of the app, they land as an unprivileged user, not root.
# This is a standard container security best practice.
RUN useradd --create-home --shell /bin/bash appuser
USER appuser

# Basic container-level health check. Docker (and later, tools that
# read Docker healthchecks) will periodically hit this URL; if it stops
# responding, the container is marked "unhealthy". This is separate
# from - but conceptually similar to - the liveness/readiness probes
# we will configure in the Helm chart (step 4).
HEALTHCHECK --interval=30s --timeout=3s CMD python -c "import urllib.request,sys; urllib.request.urlopen('http://127.0.0.1:8080/health').read(); sys.exit(0)" || exit 1

# Use the "exec form" (JSON array) rather than the shell form so the
# Python process becomes PID 1 and receives signals (e.g. SIGTERM on
# `docker stop` or a Kubernetes Pod eviction) directly and shuts down
# cleanly instead of being killed abruptly after a timeout.
CMD ["python", "app.py"]

# --- Metadata (kept LAST on purpose) ---
# VERSION is passed by Jenkins: docker build --build-arg VERSION=<n>.
# Jenkins reads this label from the "latest" image on Docker Hub and adds 1,
# so the version keeps counting even if Jenkins is reinstalled and
# BUILD_NUMBER starts again from 1.
# Why at the end: every build has a new VERSION, and a changed ARG/LABEL
# invalidates the cache of all the layers AFTER it. At the end, nothing
# comes after it, so pip install and the other layers stay cached.
ARG VERSION=1
LABEL maintainer="amir81358@gmail.com" \
      description="DockerPJ - minimal Flask app for the DevOps final project" \
      VERSION="${VERSION}"
