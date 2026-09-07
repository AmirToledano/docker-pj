"""
DockerPJ - Step 1: Containerized Python application.

A tiny Flask web app that:
  - listens on a configurable TCP port (default 8080)
  - prints a message to the console on startup
  - shows a message (including its own hostname) whenever it is accessed

The hostname is included on purpose: once this app is deployed on Kubernetes
(steps 3-4 of the project), each Pod gets its own hostname. Refreshing the
page and seeing the hostname change is a simple, visual way to prove that
Kubernetes really is load-balancing traffic across multiple replicas.
"""

import os
import socket
from datetime import datetime, timezone

from flask import Flask, jsonify

app = Flask(__name__)

# Read the port from an environment variable so it can be changed without
# touching the code (e.g. from the Dockerfile, docker run -e, or later a
# Kubernetes ConfigMap) - this is a basic 12-factor-app practice.
PORT = int(os.environ.get("APP_PORT", 8080))

# Free-text message, also overridable via env var - useful later when we
# want the ConfigMap (step 4) to change app behavior without rebuilding
# the image.
MESSAGE = os.environ.get("APP_MESSAGE", "Hello from my DevOps learning project!")


@app.route("/")
def index():
    hostname = socket.gethostname()
    now = datetime.now(timezone.utc).isoformat()
    body = (
        f"{MESSAGE}\n"
        f"Served by host: {hostname}\n"
        f"UTC time: {now}\n"
    )
    print(f"[request] served by {hostname} at {now}")
    return body, 200, {"Content-Type": "text/plain; charset=utf-8"}


@app.route("/health")
def health():
    # A dedicated health endpoint. It does nothing fancy today, but in
    # step 4 Kubernetes will call this URL itself (liveness/readiness
    # probes) to decide whether this Pod is alive and ready for traffic.
    return jsonify(status="ok"), 200


if __name__ == "__main__":
    print(f"Starting app on 0.0.0.0:{PORT} ...")
    # host="0.0.0.0" is required so the app accepts connections from
    # OUTSIDE the container, not only from localhost inside it.
    app.run(host="0.0.0.0", port=PORT)
