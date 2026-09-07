# DockerPJ - Step 1: Containerized Python App

A minimal Flask web application, containerized with Docker. This is **Step 1**
of a bigger DevOps learning project whose end goal is a fully automated
CI/CD pipeline that deploys this app to Kubernetes via Helm.

## Project roadmap

1. **App + Docker** (this step) - Python app, `Dockerfile`, local image build.
2. **Docker Hub** - push the built image to a container registry.
3. **Manual Kubernetes run** - run the image on a cluster by hand (`kubectl run` / a raw manifest).
4. **Helm Chart** - package Deployment, Service, Ingress and ConfigMap (later: HPA + monitoring) into a Helm chart.
5. **Pipeline** - on every commit: `git pull` -> `docker build` -> `docker push` -> `helm upgrade --install`.

## What the app does

- Listens on port `8080` (configurable via the `APP_PORT` environment variable).
- Every request to `/` returns a text message plus the container/Pod hostname
  and the current UTC time - useful later for proving Kubernetes is really
  load-balancing across multiple replicas.
- `/health` returns `{"status": "ok"}` - a placeholder for Kubernetes
  liveness/readiness probes in step 4.

## Run it locally (no Docker)

```bash
python3 -m venv .venv
source .venv/bin/activate          # Windows: .venv\Scripts\activate
pip install -r requirements.txt
python app.py
```

Then open http://localhost:8080 (or `curl localhost:8080`).

## Build and run with Docker

```bash
# Build the image. Replace YOURNAME with your Docker Hub username later
# (needed for Step 2); for now any local tag works.
docker build . -t YOURNAME

# Run a container from it, mapping container port 8080 to host port 8080.
docker run --rm -p 8080:8080 YOURNAME
```

Then visit http://localhost:8080 again - this time the request is served
from inside the container.

## Environment variables

| Variable      | Default                                  | Purpose                              |
|---------------|-------------------------------------------|---------------------------------------|
| `APP_PORT`    | `8080`                                    | Port the Flask app listens on         |
| `APP_MESSAGE` | `Hello from my DevOps learning project!`  | Message shown on the `/` endpoint     |

## Notes / assumptions

- **Port 8080** was chosen because it doesn't require root privileges
  inside the container (ports < 1024 do) and is a common convention for
  containerized web apps. Change `APP_PORT` (and the `EXPOSE` line in the
  `Dockerfile`) if you prefer another port.
- **`YOURNAME`** in the build command is a placeholder. In Step 2 it should
  become `<your-dockerhub-username>/<image-name>` so it can be pushed to
  Docker Hub, e.g. `docker build . -t myuser/devops-app:1.0`.
