# DockerPJ - End-to-End DevOps Practical Project

A small Flask web app, containerized with Docker, scanned and built by Jenkins,
and deployed to Kubernetes by ArgoCD using GitOps.

This is the **Code Repo** of the course final project. The full project is 3 repos:

| Repo | What's in it |
|---|---|
| **docker-pj** (this repo) | App, `Dockerfile`, `Jenkinsfile`, Helm chart |
| [gitops](https://github.com/AmirToledano/gitops) | Rendered manifests per department/environment + the ArgoCD ApplicationSet |
| [terraform-builder](https://github.com/AmirToledano/terraform-builder) | EC2 `builder` server on AWS: Docker + the app, installed and checked automatically |

## The flow, end to end

```
git push (this repo)
  -> Jenkins (Poll SCM, every 5 min)
       Calc Version -> (Trivy FS scan + docker build, in parallel) -> Trivy image scan
       -> smoke test -> docker push
       -> helm template ./helmchart -f values-<env>.yaml --set image.tag=<version>
       -> commit to gitops: systems/finance/<env>/docker-pj.yaml
  -> ArgoCD (ApplicationSet in the gitops repo) sees the new commit
  -> deploys it to the cluster, namespace "finance"
```

Jenkins never talks to the cluster. It only writes to Git; ArgoCD, inside the
cluster, pulls from Git. Git is the single source of truth for what runs.

## Repo structure

```
app.py               Flask app (/ and /health)
requirements.txt     Python dependencies
Dockerfile           Image build (non-root, HEALTHCHECK, VERSION label at the end)
Jenkinsfile          CI/CD pipeline
helmchart/
  Chart.yaml
  values.yaml        Defaults shared by all environments
  values-dev.yaml    DEV:  1 replica, dev.docker-pj.local
  values-qa.yaml     QA:   2 replicas, qa.docker-pj.local
  values-prd.yaml    PRD:  3 replicas, prd.docker-pj.local
  templates/         Deployment, Service, Ingress, ConfigMap
```

## What the app does

- Listens on port `8080` (configurable via the `APP_PORT` environment variable).
- `/` returns a message plus the Pod hostname and the current UTC time - useful
  for seeing Kubernetes load-balance across replicas.
- `/health` returns `{"status": "ok"}` - used by the readiness/liveness probes.

## CI/CD pipeline (Jenkins)

Defined in `Jenkinsfile`. Every build runs in a fresh Kubernetes pod with 4
containers: `jnlp` (git), `docker` (docker-in-docker: build/push), `trivy`
(scans), `helm` (render). Tool images are pinned (`docker:27-dind`,
`alpine/helm:3.16.3`) so a new tool release can't break the pipeline; Trivy stays on
`latest` on purpose, to always have the newest scanner. Only one build runs at a
time (`disableConcurrentBuilds`), so two builds never push to gitops together.

1. **checkout** - pulls this repo.
2. **Calc Version** - next image version (see "Image versioning").
3. **FS Scan** (parallel with Build) - `trivy fs` scans the source and dependencies. **Quality gate:** fails on HIGH/CRITICAL vulnerabilities that have a fix.
4. **Build Image** - one `docker build --build-arg VERSION=<n>` with two tags: `<n>` and `latest`. Then `docker save` to a tar file for the scan.
5. **Image Scan** - `trivy image --input image.tar` scans the image before it is pushed. **Quality gate:** a HIGH/CRITICAL vulnerability with a fix stops the build, so a vulnerable image is never pushed.
6. **Smoke Test** - runs the new image and calls `/health` inside it. An image that does not start never reaches Docker Hub.
7. **push** - `docker login` (Jenkins credential `dockerhub-creds`) + `docker push` of both tags.
8. **Deploy (GitOps)** - clones the gitops repo (credential `github-creds`), renders
   the chart with `helm template` for the target environment and writes it to
   `systems/finance/<env>/docker-pj.yaml`. Commits and pushes only if the file changed.
9. **Slack** - a message at the end of every build: green on success, red on failure
   (webhook in the Jenkins credential `slack-webhook`, Secret text). If the credential is
   missing the message is skipped and the build is not affected.

### Slack notifications

Every build sends a message to the #pipeline-alerts channel, green on success and red on failure.

![Slack pipeline alerts](docs/slack-pipeline-alerts.png)

### Security gates - why `--ignore-unfixed`

- The gate blocks HIGH and CRITICAL vulnerabilities **that already have a fixed version**,
  because those are the ones we can act on.
- The `Dockerfile` runs `apt-get upgrade` and upgrades `pip`, so the image already contains
  every available fix of its base image.
- A vulnerability with no fix yet is still shown by Trivy, but it can't block every build
  forever: there is nothing to upgrade to.

### Environments and promotion

- The job has one parameter: `ENV` (`dev` / `qa` / `prd`).
- **Every commit deploys to `dev` automatically** (Poll SCM runs with the default, `dev`).
- **qa / prd are a human decision**: Jenkins -> docker-pj -> *Build with Parameters* -> pick the environment.
  The machine does the rest. "Humans decide, machines execute."
- Each environment gets its own values file (`-f values-<env>.yaml`): replicas, Ingress host, message.
- The lab has one cluster and the namespace is the department, so ArgoCD deploys
  only `dev` (see the gitops repo README). qa/prd files are still rendered and
  versioned in Git, ready for a cluster per environment.

### Image versioning

- The `Dockerfile` ends with `ARG VERSION=1` and `LABEL VERSION="${VERSION}"`, so every image carries its own version number.
- **Calc Version** pulls `latest` from Docker Hub, reads that label and adds 1. No image or no label -> starts from 1.
- If that tag already exists on Docker Hub, it keeps counting up, so a published version is never overwritten.
- Why not `BUILD_NUMBER`: if Jenkins is reinstalled, its build counter starts again from 1 and would overwrite old tags. Docker Hub is the source of truth for the last version.
- Why the labels are at the end of the `Dockerfile`: the version changes on every build, and a changed `ARG`/`LABEL` invalidates the cache of every layer after it. At the end, all earlier layers (like `pip install`) stay cached.

### Job setup (one time)

Pipeline job `docker-pj`: *Pipeline script from SCM*, Git, branch `*/main`,
script path `Jenkinsfile`. The Poll SCM trigger and the `ENV` parameter are
defined in the `Jenkinsfile` itself (`properties`), so they are created on the
first run. Credentials in Jenkins: `dockerhub-creds`, `github-creds`, `slack-webhook` (optional).

## Run it locally (no Docker)

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
python app.py
curl localhost:8080
```

## Build and run with Docker

```bash
docker build . -t amirtoledano/docker-pj
docker run --rm -p 8080:8080 amirtoledano/docker-pj
curl localhost:8080
```

## See what Jenkins writes to the gitops repo

```bash
helm template docker-pj ./helmchart -f ./helmchart/values-dev.yaml --set image.tag=4
```

## Environment variables

| Variable      | Default                                  | Purpose                              |
|---------------|-------------------------------------------|---------------------------------------|
| `APP_PORT`    | `8080`                                    | Port the Flask app listens on         |
| `APP_MESSAGE` | `Hello from my DevOps learning project!`  | Message shown on the `/` endpoint     |

In Kubernetes both come from the chart's ConfigMap (`envFrom`), so they change
without rebuilding the image.

## Notes

- **Helm chart:** the Service type comes only from `values.yaml` (`ClusterIP`; outside
  traffic enters through the Ingress). The Deployment has a `checksum/config` annotation
  (hash of the ConfigMap), so a config change rolls the pods and they read the new values.
- **Port 8080**: above 1024, so the app runs as a non-root user. The Service
  exposes port 80 and forwards to 8080.
- The Dockerfile starts with `apt-get upgrade` so the image includes the base OS security fixes (needed by the Trivy gate).
- Tested on **minikube** (docker driver, WSL2). The cluster IP isn't reachable
  from WSL2, so Ingress checks use a port-forward to the ingress controller:
  ```bash
  kubectl port-forward -n ingress-nginx svc/ingress-nginx-controller 8080:80 &
  curl -H "Host: dev.docker-pj.local" http://localhost:8080
  ```
