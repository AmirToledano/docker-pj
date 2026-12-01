# DockerPJ - End-to-End DevOps Practical Project

A small Flask web app, containerized with Docker and deployed to Kubernetes
through a Helm chart, with a fully automated Jenkins CI/CD pipeline.

This repo is the **Code Repo** piece of a larger course assignment ("End-to-End
DevOps Practical Exam") that also expects a GitOps repo, a Terraform repo, and
optionally a Shared Libraries repo - see [Status vs. official requirements](#status-vs-official-requirements) below.

## Project roadmap - all 5 steps complete and verified

1. **App + Docker** - `app.py`, `Dockerfile`, `requirements.txt`, local image build. ✅
2. **Docker Hub** - image pushed to `amirtoledano/docker-pj` (tags `latest`, `v1`, and a numbered version tag per pipeline run - see "Image versioning" below). ✅
3. **Manual Kubernetes run** - deployed by hand on minikube (`kubectl run` / raw manifest) before the Helm chart existed. ✅
4. **Helm Chart** - `helmchart/` with `Chart.yaml`, `values.yaml`, `templates/` (Deployment, Service, Ingress, ConfigMap). Ingress verified working end-to-end via `kubectl port-forward` + `curl -H "Host: docker-pj.local"`. ✅
5. **Jenkins CI/CD pipeline** - triggered automatically on every commit (Poll SCM). ✅

## What the app does

- Listens on port `8080` (configurable via the `APP_PORT` environment variable).
- Every request to `/` returns a text message plus the container/Pod hostname
  and the current UTC time - useful for proving Kubernetes is really
  load-balancing across multiple replicas.
- `/health` returns `{"status": "ok"}` - used as the liveness/readiness probe
  in the Helm Deployment template.

## CI/CD pipeline (Jenkins)

Defined in `Jenkinsfile`. Runs as a Kubernetes pod with 4 containers
(`jnlp`, `docker:dind`, `trivy`, `helm`) and does, on every commit:

1. **Checkout** - pulls this repo.
2. **Calc Version** - reads the `VERSION` label of `amirtoledano/docker-pj:latest` on Docker Hub and adds 1 (see "Image versioning").
3. **FS Scan** (parallel with Build) - `trivy fs .` scans source + dependencies.
4. **Build Image** - one `docker build --build-arg VERSION=<n>` with two tags: `<n>` and `latest`.
5. **Image Scan** - `trivy image` scans the built image before it's pushed.
6. **Push** - `docker login` + `docker push` to Docker Hub (`amirtoledano/docker-pj`).
7. **Deploy** - `helm template` (renders the chart; does not apply it to the cluster).
8. **Update GitOps** - writes the new version into the `gitops` repo, and ArgoCD syncs it to the cluster.

### Image versioning

- The `Dockerfile` ends with `ARG VERSION=1` and `LABEL VERSION="${VERSION}"`, so every image carries its own version number.
- The **Calc Version** stage pulls `latest` from Docker Hub, reads that label and adds 1. No image or no label -> starts from 1.
- If that tag already exists on Docker Hub, it keeps counting up, so a published version is never overwritten.
- Why not `BUILD_NUMBER`: if Jenkins is reinstalled, its build counter starts again from 1 and would overwrite old tags. Docker Hub is the source of truth for the last version.
- Why the labels are at the end of the `Dockerfile`: the version changes on every build, and a changed `ARG`/`LABEL` invalidates the cache of every layer after it. At the end, all earlier layers (like `pip install`) stay cached.

Job config: Pipeline script from SCM, Git, branch `*/main`, script path
`Jenkinsfile`, Poll SCM `H/5 * * * *`. Docker Hub credentials stored in Jenkins
as `dockerhub-creds`.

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
docker build . -t amirtoledano/docker-pj
docker run --rm -p 8080:8080 amirtoledano/docker-pj
```

## Deploy with Helm

```bash
helm upgrade --install docker-pj ./helmchart
kubectl port-forward svc/docker-pj 8080:8080 &
curl localhost:8080
```

With Ingress enabled (`ingress.enabled: true` in `values.yaml`):

```bash
kubectl port-forward -n ingress-nginx svc/ingress-nginx-controller 8080:80 &
curl -H "Host: docker-pj.local" http://localhost:8080
```

## Environment variables

| Variable      | Default                                  | Purpose                              |
|---------------|-------------------------------------------|---------------------------------------|
| `APP_PORT`    | `8080`                                    | Port the Flask app listens on         |
| `APP_MESSAGE` | `Hello from my DevOps learning project!`  | Message shown on the `/` endpoint     |

## Status vs. official requirements

The course's official exam document describes a larger setup than this repo
alone covers. Honest status as of now:

| Requirement (per exam doc) | Status |
|---|---|
| Code Repo (app + Dockerfile + Jenkinsfile + Helm chart) | ✅ Done - this repo |
| Docker Hub image | ✅ Done |
| Jenkins: lint/security scan + build + push | ✅ Done (Trivy FS scan + image scan) |
| Git Flow (`main` + `dev` + feature branches, no direct push to `main`) | ❌ Not yet - everything so far was pushed straight to `main` |
| GitOps repo (separate repo, ArgoCD, dev/qa/prd environments) | ❌ Not started |
| Terraform repo (EC2 provisioning) | ❓ Exam doc implies this may have already been submitted separately - needs confirmation |
| Official app (Flask + boto3 showing EC2/VPC/LB/AMI) vs. this simple app | ❓ Unclear whether the simple app here is sufficient or must be replaced - needs confirmation from the instructor |
| Shared Libraries repo | ⚪ Marked optional in the exam doc |

The two `❓` items are blocked on clarification from the instructor and could
change how this repo is structured, so they're intentionally not guessed at
here.

## Notes / assumptions

- **Port 8080** was chosen because it doesn't require root privileges inside
  the container and is a common convention for containerized web apps.
- Kubernetes testing was done on **minikube** (driver: docker); the internal
  cluster IP isn't reachable directly from a WSL2 host, so all
  Service/Ingress checks use `kubectl port-forward` rather than
  `minikube service` or a direct `curl` to the cluster IP.
