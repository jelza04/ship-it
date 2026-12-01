# Ship It: CI/CD with Jenkins and GitHub Actions, from zero to pro

You will build **two complete CI/CD pipelines**, one in **GitHub Actions** and one in **Jenkins**, for the same small web service (the *Chai Stall*). Both pipelines will:

1. **test** the code,
2. run **quality gates** (secret scan, Helm chart lint),
3. **build** a Docker image,
4. **scan** it for vulnerabilities,
5. **smoke-test** the image,
6. **publish** it to a registry,
7. **deploy to staging** on Kubernetes (with an automatic rollback if it is unhealthy),
8. wait for a **human approval**,
9. **deploy to production**.

Then you will break each gate on purpose and watch it stop the bad change. At the end there is a "level up" section with what professionals add on top.

> **How to use this guide:** do every step in order and type the files yourself (copy-paste is fine, but read each line). Every step ends with a **✔ check**. Don't continue until the check passes. If it fails, look in [Troubleshooting](#14-troubleshooting).

---

## Table of contents
0. [The words you need (2-minute glossary)](#0-the-words-you-need)
1. [What you are building (the big picture)](#1-the-big-picture)
2. [Prerequisites and checks](#2-prerequisites-and-checks)
3. [Tour of the project folder](#3-tour-of-the-project-folder)
4. [Do the pipeline BY HAND first](#4-do-the-pipeline-by-hand-first)
5. [The local Kubernetes platform (namespaces and registry)](#5-the-local-kubernetes-platform)
6. [The shared deploy script](#6-the-shared-deploy-script)
7. [Put the project on GitHub](#7-put-the-project-on-github)
8. [Pipeline #1: GitHub Actions](#8-pipeline-1-github-actions)
9. [Pipeline #2: Jenkins](#9-pipeline-2-jenkins)
10. [Break it on purpose (prove every gate works)](#10-break-it-on-purpose)
11. [Jenkins vs GitHub Actions, side by side](#11-jenkins-vs-github-actions)
12. [Level up: from working to pro](#12-level-up-from-working-to-pro)
13. [Clean up](#13-clean-up)
14. [Troubleshooting](#14-troubleshooting)
15. [Definition of done](#15-definition-of-done)

---

## 0. The words you need

| Word | Meaning in one line |
|---|---|
| **CI** (Continuous Integration) | Every push is automatically built and tested, so broken code is caught in minutes. |
| **CD** (Continuous Delivery / Deployment) | Every good build is automatically deployed. *Delivery* = a human presses "go" for production; *Deployment* = no human at all. |
| **Pipeline** | The ordered list of steps that a commit goes through (test → build → deploy). Written as code in a file in your repo. |
| **Stage / Job / Step** | A pipeline is made of stages (Jenkins) or jobs (GitHub Actions); each contains steps (single commands). |
| **Runner / Agent** | The machine that actually runs the steps. GitHub gives you a fresh Linux VM per job; Jenkins runs on your own server. |
| **Artifact** | A file the pipeline produces and keeps (the image, a test report, `build-info.json`). |
| **Image** | A packaged app (Docker). Built once, deployed everywhere: staging and production run the *same* bytes. |
| **Registry** | A server that stores images (Docker Hub, GHCR = GitHub Container Registry, or your own). |
| **Tag** | The version label of an image: `chai-stall:1.0.7`. |
| **Kubernetes (k8s)** | Runs your containers on a cluster of machines, restarts them, scales them. |
| **Namespace** | A folder inside Kubernetes. We use `stall-staging` and `stall-prod` as our two environments. |
| **Helm / chart** | Helm is the package manager for Kubernetes; a chart is a templated set of Kubernetes YAML for one app. A **release** is one installed copy of a chart. |
| **Gate** | A step that can stop the pipeline (failing tests, a found secret, a critical CVE, an unhealthy deploy, a human saying no). |
| **Smoke test** | A tiny "is it alive and is it the right version?" check right after starting something. |
| **Rollback** | Going back to the previous working version automatically when the new one is unhealthy. |
| **Secret / credential** | A password, token or kubeconfig. It never goes into Git: it lives in the CI's credential store. |

---

## 1. The big picture

```
                 you: git push
                        │
                        ▼
                ┌───────────────┐
                │    GitHub     │  (your repo: code + pipeline files)
                └──────┬────────┘
          ┌────────────┴─────────────────┐
          ▼                              ▼
 ┌──────────────────────┐      ┌──────────────────────────────┐
 │   GitHub Actions     │      │   Jenkins (in Docker on      │
 │   (GitHub's VMs)     │      │   YOUR PC, polls GitHub)     │
 └─────────┬────────────┘      └──────────────┬───────────────┘
           │ same stages in both:             │
           │ test → secret scan + helm lint → build image → Trivy scan
           │ → smoke test → push → deploy staging → APPROVAL → deploy prod
           ▼                                  ▼
 ┌──────────────────────┐      ┌──────────────────────────────┐
 │ GHCR (ghcr.io)       │      │ registry in your cluster     │
 │ + a throw-away       │      │ (localhost:5000)             │
 │   kind cluster per   │      │ + Docker Desktop Kubernetes  │
 │   deploy job         │      │   stall-staging / stall-prod │
 └──────────────────────┘      └──────────────────────────────┘
```

Two important design ideas you will see everywhere:

* **One deploy script, two CIs.** The deploy logic lives in `ci/scripts/deploy.sh` in *your repo*. Jenkins and GitHub Actions both just call it. That way the pipelines stay short, and you can run the exact same deploy by hand on your laptop. Professionals do this all the time: the CI file says **what runs when**, scripts say **how**.
* **Build once, deploy many.** The image is built one time, tagged `1.0.<build number>`, and that *same* image goes to staging and then production. You never rebuild for production.

---

## 2. Prerequisites and checks

### 2.1 What you need
| Tool | Why | Check |
|---|---|---|
| **Docker Desktop** with **Kubernetes enabled** (Settings → Kubernetes → Enable) and **≥ 6 GB memory** (Settings → Resources) | builds images, runs Jenkins, runs the cluster | `docker version` and `kubectl get nodes` |
| **kubectl** | talks to Kubernetes | `kubectl version --client` |
| **Helm** | deploys the chart | `helm version` |
| **Git** + **Git Bash** | version control; the terminal we use | `git --version` |
| **Python 3.11+** | run the unit tests locally | `python --version` |
| A **GitHub account** | hosts the repo and runs Actions | log in at github.com |

On this PC all of these are already installed (Docker 29, kubectl 1.36, Helm 4, Python 3.13, a 2-node Docker Desktop cluster).

### 2.2 Which terminal
Use **Git Bash** for every command in this guide (Start menu → "Git Bash", or in VS Code: terminal panel → the **˅** next to **+** → **Git Bash**). The pipelines run on Linux, and Git Bash speaks the same language, so what you type here is what the pipeline types.

> ⚠ **Not PowerShell.** In Windows PowerShell, `curl` is a shortcut for `Invoke-WebRequest`, which doesn't understand `-s` or `-X`. It fails or asks `Supply values for the following parameters: Uri:` (press `Ctrl+C` to get out). Commands like `sed`, `cat <<'EOF'` and `$(...)` don't work there either. How to tell where you are: a Git Bash prompt ends with `$`, a PowerShell prompt starts with `PS C:\...>`. (In PowerShell, `curl.exe` runs the real curl if you ever need it.)

Go to the project:
```bash
cd ~/OneDrive/Documents/DEVOPS/ship-t
```

### 2.3 Check everything
```bash
docker version --format '{{.Server.Version}}'
kubectl config current-context
kubectl get nodes
helm version --short
python --version
```
✔ A Docker version; the context is `docker-desktop`; every node is `Ready`; a Helm version; Python 3.11 or newer.

> ⚠ `kubectl config current-context` **must** say `docker-desktop`. If it names a real company cluster, stop: switch with `kubectl config use-context docker-desktop`. You never practise on a cluster you don't own.

---

## 3. Tour of the project folder

```
ship-t/
├── app/                     the service (Python, standard library only)
│   ├── app.py               web app: /, /order, /api/info, /healthz, /readyz, /metrics
│   ├── tests/test_app.py    8 unit tests
│   └── Dockerfile           small, non-root (USER 10001), with a HEALTHCHECK
├── chart/chai-stall/        Helm chart: Deployment, Service, PDB, NetworkPolicy, HPA, smoke test
│   ├── values.yaml          defaults
│   ├── values-staging.yaml  1 replica
│   └── values-prod.yaml     3 replicas + PodDisruptionBudget + NetworkPolicy
├── ci/scripts/
│   ├── secret-scan.sh       fails if it finds something that looks like a password/key
│   └── diagnose.sh          prints the evidence when a deploy is unhealthy
├── k8s/
│   ├── namespaces.yaml      stall-staging + stall-prod (enforce Pod Security "restricted")
│   └── registry.yaml        an image registry inside your cluster
├── course/                  the ORIGINAL files cloned from the course (reference only, see below)
└── guide.md                 this file
```

**Where it came from.** You asked to clone `cicd-observability/projects/ship-it` from `github.com/vellankikoti/docker-k8s-zero-to-hero`. That folder alone **cannot run**: its Jenkinsfile expects a whole platform that the course's other scripts install inside Kubernetes (a Git server, Jenkins in the cluster, scripts mounted from a ConfigMap), and the app and chart live in other folders of that repo. So the setup was:

* the original `ship-it` folder → `course/` (untouched; its `README.md` is a great read for the advanced release strategies: blue/green and canary);
* `cicd-observability/app` → `app/`;
* `cicd-observability/k8s/chart/chai-stall` → `chart/chai-stall/`;
* `cicd-observability/k8s/pipeline/{secret-scan,diagnose}.sh` → `ci/scripts/`.

To reproduce that yourself (a "sparse checkout" downloads only some folders of a big repo):
```bash
git clone --depth 1 --filter=blob:none --sparse https://github.com/vellankikoti/docker-k8s-zero-to-hero.git /tmp/zth
git -C /tmp/zth sparse-checkout set cicd-observability
ls /tmp/zth/cicd-observability
```

**Your job in this guide** is to write the files that are still missing:

| You will create | Section |
|---|---|
| `ci/scripts/deploy.sh` | 6 |
| `.gitignore`, `.gitattributes` | 7 |
| `.github/workflows/ci-cd.yml` | 8 |
| `jenkins/Dockerfile`, `jenkins/plugins.txt`, `jenkins/docker-compose.yml` | 9 |
| `Jenkinsfile` | 9 |

---

## 4. Do the pipeline BY HAND first

> **Rule #1 of CI/CD:** never automate something you have not done by hand. If you can't do it in a terminal, you can't debug it in a pipeline.

### 4.1 Test
```bash
cd app
python -m unittest discover -s tests -v
cd ..
```
✔ `Ran 8 tests ... OK`.

### 4.2 Build the image
```bash
docker build --build-arg APP_VERSION=0.0.1 -t chai-stall:0.0.1 app
```
`--build-arg APP_VERSION=...` bakes the version into the image. The app prints it on `/api/info`, and the deploy's smoke test checks it, so **a wrong version can never pass as the right one**.

✔ It ends with `naming to docker.io/library/chai-stall:0.0.1`.

### 4.3 Run and smoke-test it
```bash
docker run -d --name chai -p 8085:8080 chai-stall:0.0.1
sleep 3
curl -s localhost:8085/readyz
curl -s localhost:8085/api/info
curl -s -X POST 'localhost:8085/order?item=chai'
```
✔ `{"status": "ready"}`, then `"version": "0.0.1"`, then `{"ok": true, "item": "chai", "price_inr": 10, ...}`. Open http://localhost:8085 in the browser too.

Clean up:
```bash
docker rm -f chai
```

### 4.4 Lint the chart
```bash
helm lint chart/chai-stall --set image.tag=0.0.1
helm template chai-stall chart/chai-stall -f chart/chai-stall/values-prod.yaml --set image.tag=0.0.1 | less
```
✔ `1 chart(s) linted, 0 chart(s) failed`. In `less`, scroll through the YAML Helm *would* send to Kubernetes (press `q` to quit). Find `replicas: 3`, the `securityContext`, the probes.

You just did by hand: **test → build → smoke test → lint.** Everything the pipelines do is these same commands plus "push" and "deploy".

---

## 5. The local Kubernetes platform

Your Docker Desktop cluster runs in **kind mode** (its nodes are themselves containers). One consequence, tested on this PC: **the cluster cannot see an image that exists only in your local Docker.** A Pod using `chai-stall:0.0.1` fails with `ErrImageNeverPull`/`ImagePullBackOff`. So images must go through a **registry**.

### 5.1 Install namespaces and the registry
```bash
kubectl apply -f k8s/namespaces.yaml
kubectl apply -f k8s/registry.yaml
kubectl -n registry rollout status deploy/registry
kubectl -n registry get svc registry
```
✔ `deployment "registry" successfully rolled out`, and the Service shows `5000:30500/TCP`.

(These were already applied once during setup; applying again is harmless: `kubectl apply` is **idempotent**, it only changes what differs. That property is exactly what makes pipelines safe to re-run.)

### 5.2 One registry, two addresses
| Who | Uses | Why |
|---|---|---|
| your Docker (and Jenkins, which uses your Docker) **pushes** to | `localhost:5000` | Docker Desktop publishes the LoadBalancer port on your PC |
| each Kubernetes node **pulls** from | `localhost:30500` | the NodePort; "localhost" for a node means the node itself |

Same storage, same image, two doors. When an image "can't be pulled", always ask: **who is pulling, and from where?**

### 5.3 Prove the round trip
```bash
docker tag chai-stall:0.0.1 localhost:5000/chai-stall:0.0.1
docker push localhost:5000/chai-stall:0.0.1
curl -s localhost:5000/v2/chai-stall/tags/list
```
✔ `{"name":"chai-stall","tags":["0.0.1", ...]}`.

### 5.4 Pod Security: your free gate
```bash
kubectl run rootpod --image=nginx -n stall-prod --dry-run=server
```
✔ It is **refused**: `violates PodSecurity "restricted:latest"`. Every image the pipeline ships must run as non-root, drop capabilities and so on, or production refuses it. You will use this in [Break it #3](#103-an-image-that-runs-as-root).

---

## 6. The shared deploy script

Create `ci/scripts/deploy.sh`:

```bash
#!/usr/bin/env bash
# deploy.sh ENVIRONMENT IMAGE_REPOSITORY TAG
#   ENVIRONMENT       staging | prod   -> namespace stall-<env>, values file chart/chai-stall/values-<env>.yaml
#   IMAGE_REPOSITORY  where the cluster pulls the image from, e.g. localhost:30500/chai-stall
#   TAG               the version, e.g. 1.0.7
#
# Shared by Jenkins AND GitHub Actions: one deploy logic, two CI systems, and you can run it by hand.
# It installs/upgrades the Helm release, waits until it is healthy, runs the chart's smoke test (helm test).
# If anything fails it prints the EVIDENCE first (a rollback would delete it), THEN rolls back, and exits 1.
set -euo pipefail

ENVIRONMENT=${1:?usage: deploy.sh staging|prod IMAGE_REPOSITORY TAG}
REPO=${2:?usage: deploy.sh staging|prod IMAGE_REPOSITORY TAG}
TAG=${3:?usage: deploy.sh staging|prod IMAGE_REPOSITORY TAG}

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
CHART="$ROOT/chart/chai-stall"
NS="stall-$ENVIRONMENT"
REL=chai-stall
TIMEOUT=${HELM_TIMEOUT:-3m}

case "$ENVIRONMENT" in
  staging|prod) ;;
  *) echo "✖ ENVIRONMENT must be 'staging' or 'prod', not '$ENVIRONMENT'"; exit 2 ;;
esac
kubectl get namespace "$NS" >/dev/null || { echo "✖ namespace $NS does not exist: kubectl apply -f k8s/namespaces.yaml"; exit 1; }

echo "▶ deploying $REPO:$TAG to $NS"
rc=0
helm upgrade --install "$REL" "$CHART" -n "$NS" -f "$CHART/values-$ENVIRONMENT.yaml" \
  --set image.repository="$REPO" --set image.tag="$TAG" \
  --wait --timeout "$TIMEOUT" || rc=$?

if [ "$rc" -eq 0 ]; then
  echo "▶ smoke test (helm test)"
  helm test "$REL" -n "$NS" --timeout 2m || rc=$?
  kubectl -n "$NS" logs "$REL-smoke" 2>/dev/null || true
fi

if [ "$rc" -ne 0 ]; then
  echo "✖ $NS is NOT healthy. Evidence, collected BEFORE rolling back:"
  bash "$HERE/diagnose.sh" "$NS" "$REL" || true
  revisions=$(helm history "$REL" -n "$NS" -o json 2>/dev/null | grep -o '"revision"' | wc -l)
  if [ "$revisions" -gt 1 ]; then
    echo "↩ rolling back to the previous revision"
    helm rollback "$REL" -n "$NS" --wait --timeout 2m || true
  else
    echo "↩ this was the first release: uninstalling it"
    helm uninstall "$REL" -n "$NS" || true
  fi
  exit 1
fi

echo "✔ $NS runs $REPO:$TAG and passed its smoke test"
kubectl -n "$NS" get deploy,pods -l app.kubernetes.io/instance="$REL" -o wide
```

**Line by line, the important bits**

* `set -euo pipefail`: stop at the first error (`-e`), treat unset variables as errors (`-u`), and fail a pipe if any part fails (`pipefail`). Put this at the top of every pipeline script you ever write.
* `${1:?usage...}`: if the argument is missing, print the usage and stop.
* `helm upgrade --install`: install the first time, upgrade afterwards. Same command every time (idempotent).
* `--wait --timeout 3m`: don't report success until all Pods are Ready (probes pass).
* `helm test`: runs the chart's `templates/tests/smoke.yaml`, a Pod that `curl`s the Service and checks `"version": "<TAG>"`.
* `|| rc=$?`: catch the failure ourselves instead of exiting, so we can print the evidence and roll back **before** exiting with 1. (Helm's `--atomic` would roll back first and delete the very Pods you need to look at.)

### 6.1 Run your first deploy by hand
```bash
bash ci/scripts/deploy.sh staging localhost:30500/chai-stall 0.0.1
```
✔ `✔ stall-staging runs localhost:30500/chai-stall:0.0.1 and passed its smoke test`.

Look at it:
```bash
kubectl -n stall-staging get all
helm list -n stall-staging
helm history chai-stall -n stall-staging
kubectl -n stall-staging port-forward svc/chai-stall 8082:80
```
Open http://localhost:8082 (press `Ctrl+C` in the terminal to stop the port-forward).

**You now have a working "pipeline" made of commands.** Sections 8 and 9 make two robots run them for you on every push.

---

## 7. Put the project on GitHub

### 7.1 `.gitignore` (what Git must never store)
Create `ship-t/.gitignore`:
```gitignore
# Python
__pycache__/
*.pyc
# build outputs
out/
image.tar
build-info.json
test-output.txt
rendered.yaml
# NEVER commit cluster credentials
jenkins/kubeconfig
*.kubeconfig
.env
```

### 7.2 `.gitattributes` (Windows line endings)
Windows writes line endings as `CRLF`; Linux shells choke on them (`$'\r': command not found`). This file forces `LF` for everything:
```gitattributes
* text=auto eol=lf
*.png binary
```

### 7.3 Create the local repository
⚠ Your whole user folder (`C:\Users\J`) is itself a Git repository. Give `ship-t` its **own** repository so the two never mix:
```bash
cd ~/OneDrive/Documents/DEVOPS/ship-t
git init -b main
git add -A
git status            # read the list: no kubeconfig, no image.tar, no __pycache__
git commit -m "Chai Stall: app, chart, deploy script"
```

### 7.4 Create the GitHub repository
1. github.com → **+** (top right) → **New repository**.
2. Name: `ship-t`. Visibility: **Public** (on a free plan, *required reviewers* for production approval only work on public repos; there are no secrets in this repo).
3. **Do not** tick "Add a README" (your repo already has content).
4. **Create repository**, then:
```bash
git remote add origin https://github.com/<YOUR-USERNAME>/ship-t.git
git push -u origin main
```
✔ Refresh the GitHub page: your files are there.

---

## 8. Pipeline #1: GitHub Actions

### 8.1 How GitHub Actions thinks
* A **workflow** is a YAML file in `.github/workflows/`. GitHub finds it by itself.
* `on:` says **when** it runs (a push, a pull request, a button).
* A workflow has **jobs**. Jobs run **in parallel** unless one says `needs: [other-job]`.
* Each job runs on a **fresh VM** (`runs-on: ubuntu-latest`) that is thrown away afterwards. Nothing survives between jobs except **outputs** and **artifacts** you pass on purpose.
* A job has **steps**: either `run:` (a shell command) or `uses:` (a ready-made action, like a library).
* **Environments** (`environment: production`) can require a human to approve before the job starts.

### 8.2 Where does it deploy?
GitHub's VMs are on the internet; your Docker Desktop cluster is on your PC and **not reachable** from there (good!). So each deploy job creates a **throw-away Kubernetes cluster with kind** inside the VM, loads the image, and runs the *same* `deploy.sh`. This proves the chart, the image and the deploy logic really work on Kubernetes, on every push. Deploying to a *real, long-lived* cluster is a pro step: see [12.6](#126-github-actions-deploying-to-a-real-cluster).

### 8.3 Write the workflow
Create `.github/workflows/ci-cd.yml`:
```bash
mkdir -p .github/workflows
```

```yaml
# The Chai Stall CI/CD pipeline on GitHub Actions.
# test (3 Python versions) + quality gates  ->  build, scan, smoke-test, publish  ->  staging  ->  approval  ->  production
name: CI/CD

on:
  push:
    branches: [main]          # every push to main runs the whole pipeline, deploys included
  pull_request:
    branches: [main]          # a pull request runs only the checks (the deploy jobs require main)
  workflow_dispatch:          # a "Run workflow" button in the Actions tab

# Least privilege: by default the job's token can only READ the code.
permissions:
  contents: read

# A new push to a pull request cancels its older run. On main we never cancel (never stop a deploy halfway).
concurrency:
  group: ci-cd-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

env:
  IMAGE_NAME: chai-stall

jobs:
  # ---------------------------------------------------------------- CI: is the code good?
  test:
    name: Unit tests (Python ${{ matrix.python }})
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        python: ['3.11', '3.12', '3.13']      # three jobs, in parallel, one per version
    steps:
      - uses: actions/checkout@v5
      - uses: actions/setup-python@v6
        with:
          python-version: ${{ matrix.python }}
      - name: Run the tests
        working-directory: app
        run: python -m unittest discover -s tests -v

  quality-gates:
    name: Secret scan + Helm lint
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      - name: Secret scan
        run: bash ci/scripts/secret-scan.sh app chart
      - uses: azure/setup-helm@v4
      - name: Helm lint + render
        run: |
          helm lint chart/chai-stall --set image.tag=ci
          helm template chai-stall chart/chai-stall -f chart/chai-stall/values-prod.yaml --set image.tag=ci > /dev/null

  # ---------------------------------------------------------------- build ONE image, check it, publish it
  build:
    name: Build, scan, smoke-test, publish
    needs: [test, quality-gates]              # waits for ALL test jobs and the gates
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: write                         # only THIS job may push to GitHub's container registry
    outputs:
      image: ${{ steps.vars.outputs.image }}
      version: ${{ steps.vars.outputs.version }}
    steps:
      - uses: actions/checkout@v5

      - name: Work out the image name and version
        id: vars
        run: |
          echo "image=ghcr.io/${GITHUB_REPOSITORY_OWNER,,}/${IMAGE_NAME}" >> "$GITHUB_OUTPUT"
          echo "version=1.0.${GITHUB_RUN_NUMBER}" >> "$GITHUB_OUTPUT"

      - name: Build the image
        run: |
          docker build --build-arg APP_VERSION=${{ steps.vars.outputs.version }} \
            -t ${{ steps.vars.outputs.image }}:${{ steps.vars.outputs.version }} app

      - name: Scan for vulnerabilities (a CRITICAL finding fails the build)
        run: |
          docker run --rm -v /var/run/docker.sock:/var/run/docker.sock aquasec/trivy:0.58.1 \
            image --no-progress --severity CRITICAL --exit-code 1 \
            ${{ steps.vars.outputs.image }}:${{ steps.vars.outputs.version }}

      - name: Smoke-test the image
        run: |
          docker run -d --name smoke -p 8080:8080 ${{ steps.vars.outputs.image }}:${{ steps.vars.outputs.version }}
          for _ in $(seq 1 20); do curl -sf localhost:8080/readyz && break; sleep 1; done
          curl -sf localhost:8080/api/info | grep -q '"version": "${{ steps.vars.outputs.version }}"'
          curl -sf -X POST 'localhost:8080/order?item=chai'

      - name: Save the image for the deploy jobs
        run: docker save ${{ steps.vars.outputs.image }}:${{ steps.vars.outputs.version }} -o image.tar
      - uses: actions/upload-artifact@v5
        with:
          name: image
          path: image.tar
          retention-days: 3

      - name: Log in to GHCR
        if: github.ref == 'refs/heads/main'
        uses: docker/login-action@v3
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}       # created for this run only, expires when it ends
      - name: Push to GHCR
        if: github.ref == 'refs/heads/main'
        run: docker push ${{ steps.vars.outputs.image }}:${{ steps.vars.outputs.version }}

      - name: Keep a build record
        run: |
          printf '{"image":"%s","version":"%s","commit":"%s","run":"%s"}\n' \
            "${{ steps.vars.outputs.image }}" "${{ steps.vars.outputs.version }}" "$GITHUB_SHA" "$GITHUB_RUN_ID" | tee build-info.json
      - uses: actions/upload-artifact@v5
        with:
          name: build-info
          path: build-info.json

  # ---------------------------------------------------------------- CD: staging, then production
  deploy-staging:
    name: Deploy to staging
    needs: build
    if: github.ref == 'refs/heads/main'
    runs-on: ubuntu-latest
    environment: staging
    steps:
      - uses: actions/checkout@v5
      - uses: actions/download-artifact@v6
        with:
          name: image
      - name: Create a throw-away Kubernetes cluster (kind)
        uses: helm/kind-action@v1
        with:
          cluster_name: ci
      - uses: azure/setup-helm@v4
      - name: Load the image into the cluster
        run: |
          docker load -i image.tar
          kind load docker-image ${{ needs.build.outputs.image }}:${{ needs.build.outputs.version }} --name ci
      - name: Create the namespaces
        run: kubectl apply -f k8s/namespaces.yaml
      - name: Deploy (helm upgrade + wait + smoke test, rollback on failure)
        run: bash ci/scripts/deploy.sh staging ${{ needs.build.outputs.image }} ${{ needs.build.outputs.version }}

  deploy-production:
    name: Deploy to production
    needs: [build, deploy-staging]
    if: github.ref == 'refs/heads/main'
    runs-on: ubuntu-latest
    environment: production                   # add "Required reviewers" to it: a human must approve (section 8.5)
    steps:
      - uses: actions/checkout@v5
      - uses: actions/download-artifact@v6
        with:
          name: image
      - name: Create a throw-away Kubernetes cluster (kind)
        uses: helm/kind-action@v1
        with:
          cluster_name: ci
      - uses: azure/setup-helm@v4
      - name: Load the image into the cluster
        run: |
          docker load -i image.tar
          kind load docker-image ${{ needs.build.outputs.image }}:${{ needs.build.outputs.version }} --name ci
      - name: Create the namespaces
        run: kubectl apply -f k8s/namespaces.yaml
      - name: Deploy (3 replicas, PDB, NetworkPolicy)
        run: bash ci/scripts/deploy.sh prod ${{ needs.build.outputs.image }} ${{ needs.build.outputs.version }}
```

**Things to understand in that file**

| Line | Why it's there |
|---|---|
| `permissions: contents: read` | The token GitHub hands each job could otherwise write to your repo. Give the minimum; the `build` job asks for `packages: write` only for itself. |
| `strategy.matrix` | One definition, three parallel jobs. This is how you test on many versions/OSes cheaply. |
| `needs:` | The arrows of your pipeline. `build` waits for every `test` job and `quality-gates`. |
| `${GITHUB_REPOSITORY_OWNER,,}` | Bash "lowercase": registry names must be lowercase, GitHub usernames may not be. |
| `$GITHUB_OUTPUT` / `outputs:` | How one job hands a value (image name, version) to later jobs. |
| `upload-artifact` / `download-artifact` | How one job hands a **file** (the image) to later jobs. Each job is a new VM! |
| `if: github.ref == 'refs/heads/main'` | Pull requests get checked, but never publish or deploy. |
| `secrets.GITHUB_TOKEN` | A short-lived token GitHub creates per run. No password stored anywhere. |
| `environment: production` | Ties the job to an environment, where you add the approval rule. |

### 8.4 Commit and push
```bash
git add .github/workflows/ci-cd.yml .gitignore .gitattributes ci/scripts/deploy.sh
git commit -m "ci: GitHub Actions pipeline"
git push
```
✔ On GitHub open the **Actions** tab: a run called *ci: GitHub Actions pipeline* starts. Click it: you see the graph `test (×3)` + `quality-gates` → `build` → `deploy-staging` → `deploy-production`.

### 8.5 Add the human approval for production
The first run creates the `staging` and `production` environments automatically (and deploys to production without asking, since no rule exists yet). Now add the rule:

1. Repo → **Settings** → **Environments** → **production**.
2. Tick **Required reviewers**, add **yourself**, **Save protection rules**.
3. Optional but realistic: **Deployment branches and tags** → *Selected branches* → add `main`.

Run the pipeline again: **Actions** → **CI/CD** → **Run workflow** → **Run workflow**.

✔ After `deploy-staging` is green, the run shows **"Waiting for review"** on `deploy-production`. Click **Review deployments** → tick *production* → **Approve and deploy**. You just did continuous **delivery**.

### 8.6 Read a run like a pro
* Click any job → expand a step to see its log. A red step is where to start reading.
* The run's **Summary** page lists the **Artifacts** (`build-info`, `image`). Download `build-info`: it says exactly which image and commit this run produced.
* Your repo's main page → **Packages** (right side): `chai-stall` with a tag per run on `main`.
* Re-run only failed jobs: **Re-run jobs → Re-run failed jobs** (saves minutes).

---

## 9. Pipeline #2: Jenkins

### 9.1 How Jenkins thinks
* **Jenkins** is a server you run yourself (here: a Docker container on your PC, at http://localhost:8080).
* A **Jenkinsfile** in your repo describes the pipeline (*Pipeline as Code*). The Jenkins **job** only says "go to this Git repo and run its `Jenkinsfile`".
* The **declarative** syntax: `pipeline { agent … options … parameters … environment … stages { stage { steps { … } } } post { … } }`.
* **Credentials** (passwords, kubeconfigs) are stored *inside Jenkins*, encrypted, and handed to a step only while it runs (`withCredentials`).
* `input` pauses the pipeline until a human clicks a button: your approval gate.
* **Plugins** add almost every feature (Git, pipeline syntax, stage view, colours...).

Our Jenkins container needs four extra tools to run the stages: **docker CLI** (it talks to Docker Desktop through the mounted Docker socket), **kubectl**, **helm**, **python3**.

### 9.2 The Jenkins image
```bash
mkdir -p jenkins
```

`jenkins/plugins.txt`:
```text
workflow-aggregator
git
github
pipeline-stage-view
pipeline-graph-view
credentials-binding
timestamper
ansicolor
ws-cleanup
```

`jenkins/Dockerfile`:
```dockerfile
# Jenkins + the tools our pipeline stages call: docker CLI, kubectl, helm, python3.
FROM jenkins/jenkins:lts-jdk21

USER root
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 curl ca-certificates \
 && rm -rf /var/lib/apt/lists/*

ARG DOCKER_VERSION=27.5.1
ARG KUBECTL_VERSION=v1.34.1
ARG HELM_VERSION=v3.16.4
# docker CLI only (the engine is Docker Desktop's, reached through the mounted socket)
RUN curl -fsSL "https://download.docker.com/linux/static/stable/x86_64/docker-${DOCKER_VERSION}.tgz" \
    | tar -xz -C /usr/local/bin --strip-components=1 docker/docker
RUN curl -fsSLo /usr/local/bin/kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl" \
 && chmod +x /usr/local/bin/kubectl
RUN curl -fsSL "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz" \
    | tar -xz -C /usr/local/bin --strip-components=1 linux-amd64/helm

# Plugins are installed at build time, so a fresh Jenkins already has them.
COPY plugins.txt /usr/share/jenkins/ref/plugins.txt
RUN jenkins-plugin-cli --plugin-file /usr/share/jenkins/ref/plugins.txt
```

`jenkins/docker-compose.yml`:
```yaml
# Jenkins for the lab:  docker compose -f jenkins/docker-compose.yml up -d --build
services:
  jenkins:
    build: .
    container_name: jenkins
    # LAB ONLY: root + the Docker socket = full control of your Docker. Fine on your own PC, never on a shared server
    # (there you would use separate build agents, see "Level up").
    user: root
    ports:
      - "8080:8080"      # the web UI
      - "50000:50000"    # for build agents (later)
    volumes:
      - jenkins_home:/var/jenkins_home                 # jobs, builds, credentials survive restarts
      - /var/run/docker.sock:/var/run/docker.sock      # docker build/push use Docker Desktop's engine
    extra_hosts:
      - "host.docker.internal:host-gateway"            # so Jenkins can reach the Kubernetes API on your PC
    restart: unless-stopped

volumes:
  jenkins_home:
```

### 9.3 Start Jenkins
```bash
docker compose -f jenkins/docker-compose.yml up -d --build
docker logs -f jenkins
```
Wait (2–5 minutes the first time) until the log says `Jenkins is fully up and running`, then press `Ctrl+C` (Jenkins keeps running).

Check the tools are inside:
```bash
docker exec jenkins sh -c 'docker version --format "docker {{.Server.Version}}" && kubectl version --client && helm version --short && python3 --version'
```
✔ Four versions. `docker 29...` proves Jenkins reaches Docker Desktop's engine.

### 9.4 Unlock Jenkins
```bash
docker exec jenkins cat /var/jenkins_home/secrets/initialAdminPassword
```
1. Open http://localhost:8080, paste that password.
2. **Install suggested plugins** (ours are already there; this adds the usual extras).
3. Create the admin user (write the password down), keep the URL `http://localhost:8080/`, **Start using Jenkins**.

### 9.5 Give Jenkins access to your cluster (a credential)
Inside the container, `127.0.0.1` is the container itself, not your PC. So we make a copy of your kubeconfig that points at `host.docker.internal` instead.

1. Find your API server address and cluster name:
   ```bash
   kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}{"\n"}{.clusters[0].name}{"\n"}'
   ```
   On this PC it printed `https://127.0.0.1:51268` and `docker-desktop`. **Your port may differ, and it can change when Docker Desktop restarts.**
2. Make the Jenkins copy (replace `51268` with your port):
   ```bash
   kubectl config view --minify --flatten > jenkins/kubeconfig
   kubectl --kubeconfig jenkins/kubeconfig config set-cluster docker-desktop \
     --server=https://host.docker.internal:51268 --tls-server-name=localhost
   ```
   `--tls-server-name=localhost`: the API server's certificate is issued for names like `localhost`, not `host.docker.internal`; this tells kubectl which name to verify.
3. Test it from inside Jenkins:
   ```bash
   docker cp jenkins/kubeconfig jenkins:/tmp/kc
   docker exec jenkins kubectl --kubeconfig /tmp/kc get nodes
   docker exec jenkins rm /tmp/kc
   ```
   ✔ Your nodes, `Ready`. ✖ A certificate error? See [Troubleshooting](#14-troubleshooting).
4. Store it in Jenkins: **Manage Jenkins → Credentials → System → Global credentials → Add Credentials**
   * Kind: **Secret file**
   * File: choose `ship-t/jenkins/kubeconfig`
   * ID: `kubeconfig` (exactly this: the Jenkinsfile asks for it by ID)
   * **Create**.

`jenkins/kubeconfig` is in `.gitignore`. Run `git status` and make sure it is **not** listed. A kubeconfig is the key to your whole cluster.

### 9.6 Write the Jenkinsfile
Create `Jenkinsfile` (no extension) in the root of `ship-t`:

```groovy
// The Chai Stall pipeline on Jenkins (declarative Pipeline as Code).
// test -> [secret scan || helm lint] -> build -> scan -> smoke test -> push -> staging -> approval -> production
pipeline {
  agent any                                  // run on the Jenkins machine itself (pro: separate agents, see guide 12.2)

  options {
    skipDefaultCheckout()                    // we check out in our own stage, so it shows in the stage view
    timestamps()
    ansiColor('xterm')
    timeout(time: 30, unit: 'MINUTES')       // a stuck build is killed, never blocks forever
    disableConcurrentBuilds()                // two deploys at once would fight over the same release
    buildDiscarder(logRotator(numToKeepStr: '20'))
  }

  parameters {
    choice(name: 'SCAN_MODE', choices: ['report', 'enforce', 'skip'],
           description: 'report = show CRITICAL vulnerabilities but never block; enforce = a CRITICAL one fails the build; skip = no scan')
    booleanParam(name: 'REQUIRE_APPROVAL', defaultValue: true,
                 description: 'Ask a human before touching production')
  }

  environment {
    TAG       = "1.0.${env.BUILD_NUMBER}"            // every build gets a new version
    PUSH_REPO = 'localhost:5000/chai-stall'          // where Docker pushes (section 5.2)
    PULL_REPO = 'localhost:30500/chai-stall'         // where the Kubernetes nodes pull from
    SMOKE     = "chai-smoke-${env.BUILD_NUMBER}"     // name of the throw-away smoke-test container
  }

  stages {
    stage('Checkout') {
      steps {
        checkout scm
        sh 'git log -1 --pretty="commit %h by %an: %s"'
      }
    }

    stage('Unit tests') {
      steps {
        dir('app') {
          // keep the exit code: piping into tee would hide a failure
          sh 'rc=0; python3 -m unittest discover -s tests -v > ../test-output.txt 2>&1 || rc=$?; cat ../test-output.txt; exit $rc'
        }
      }
    }

    stage('Quality gates') {
      parallel {
        stage('Secret scan') {
          steps { sh 'bash ci/scripts/secret-scan.sh app chart' }
        }
        stage('Helm lint') {
          steps {
            sh '''
              helm lint chart/chai-stall --set image.tag=$TAG
              helm template chai-stall chart/chai-stall -f chart/chai-stall/values-prod.yaml --set image.tag=$TAG > /dev/null
            '''
          }
        }
      }
    }

    stage('Build image') {
      steps { sh 'docker build --build-arg APP_VERSION=$TAG -t $PUSH_REPO:$TAG app' }
    }

    stage('Scan image (Trivy)') {
      when { expression { params.SCAN_MODE != 'skip' } }
      steps {
        sh '''
          EXIT=0; [ "${SCAN_MODE:-report}" = enforce ] && EXIT=1
          docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v trivy-cache:/root/.cache \
            aquasec/trivy:0.58.1 image --no-progress --severity CRITICAL --exit-code $EXIT $PUSH_REPO:$TAG
        '''
      }
    }

    stage('Smoke test the image') {
      steps {
        sh '''
          docker run -d --name $SMOKE $PUSH_REPO:$TAG
          for i in $(seq 1 20); do
            docker exec $SMOKE python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/readyz')" && break
            sleep 1
          done
          docker exec $SMOKE python -c "import json, urllib.request; i = json.load(urllib.request.urlopen('http://127.0.0.1:8080/api/info')); print(i); assert i['version'] == '$TAG'"
        '''
      }
    }

    stage('Push image') {
      steps { sh 'docker push $PUSH_REPO:$TAG' }
    }

    stage('Record the artifact') {
      steps {
        sh '''
          DIGEST=$(docker inspect --format '{{index .RepoDigests 0}}' $PUSH_REPO:$TAG)
          printf '{"version":"%s","image":"%s:%s","digest":"%s","commit":"%s","build":"%s"}\n' \
            "$TAG" "$PULL_REPO" "$TAG" "$DIGEST" "$(git rev-parse --short HEAD)" "$BUILD_NUMBER" | tee build-info.json
        '''
        archiveArtifacts artifacts: 'build-info.json, test-output.txt', fingerprint: true
      }
    }

    stage('Deploy to staging') {
      steps {
        withCredentials([file(credentialsId: 'kubeconfig', variable: 'KUBECONFIG')]) {
          sh 'bash ci/scripts/deploy.sh staging $PULL_REPO $TAG'
        }
      }
    }

    stage('Approval') {
      when { expression { params.REQUIRE_APPROVAL != false } }
      steps {
        timeout(time: 15, unit: 'MINUTES') {
          input message: "Staging runs ${TAG}. Ship it to production?", ok: 'Ship it'
        }
      }
    }

    stage('Deploy to production') {
      steps {
        withCredentials([file(credentialsId: 'kubeconfig', variable: 'KUBECONFIG')]) {
          sh 'bash ci/scripts/deploy.sh prod $PULL_REPO $TAG'
        }
      }
    }
  }

  post {
    always  { sh 'docker rm -f $SMOKE >/dev/null 2>&1 || true' }
    success { echo "✅ ${TAG} is live in stall-prod:  kubectl -n stall-prod get deploy,pods" }
    failure { echo '❌ Build failed: open the FIRST red stage. A failed deploy printed its evidence (the ──── sections) before rolling back.' }
  }
}
```

**Things to understand in that file**

| Piece | Why |
|---|---|
| `sh '...'` vs `sh "..."` | Single quotes: the **shell** expands `$TAG` (safe, the normal choice). Double quotes: **Groovy** expands `${TAG}` before the shell sees it. Use double quotes only when you need a Groovy value; never put a secret in one. |
| `environment { TAG = ... }` | Becomes an environment variable for every `sh` step. |
| `parallel { }` | The secret scan and the lint run at the same time. |
| `when { expression { ... } }` | Skip a stage conditionally. `params.REQUIRE_APPROVAL != false` is also true on the very first build, when Jenkins does not know the parameters yet. |
| `withCredentials([file(...)])` | Jenkins writes the kubeconfig to a temp file, sets `KUBECONFIG` to its path for this block only, and deletes it afterwards. |
| `input` inside `timeout` | Waits for a human, but gives up (and fails) after 15 minutes instead of blocking forever. |
| `archiveArtifacts ... fingerprint: true` | Keeps the files with the build, and tracks them across builds. |
| `post { always { } }` | Clean-up that runs even when a stage failed. |

Commit and push:
```bash
git add Jenkinsfile jenkins/Dockerfile jenkins/plugins.txt jenkins/docker-compose.yml
git status        # jenkins/kubeconfig must NOT be in the list
git commit -m "ci: Jenkins pipeline"
git push
```

### 9.7 Create the Jenkins job
1. Jenkins → **New Item** → name `chai-stall` → **Pipeline** → **OK**.
2. **Triggers**: tick **Poll SCM**, Schedule: `H/2 * * * *` (check GitHub every ~2 minutes; `H` spreads the load).
3. **Pipeline**: Definition **Pipeline script from SCM** → SCM **Git** → Repository URL `https://github.com/<YOUR-USERNAME>/ship-t.git` → Credentials *none* (public repo) → Branch Specifier `*/main` → Script Path `Jenkinsfile`.
4. **Save**.

> Why polling and not a webhook? A webhook is GitHub calling Jenkins, and GitHub cannot reach `localhost:8080` on your PC. Polling is Jenkins calling GitHub, which works. Webhooks are in [12.3](#123-webhooks-instead-of-polling).

### 9.8 First run
1. Click **Build Now** (the first time, it is "Build Now"; after one run Jenkins knows the parameters and shows **Build with Parameters**).
2. Click the build number → **Console Output** to follow it live, or open the job page to see the **Stage View**.
3. At **Approval** the build pauses: hover the stage or open the console and click **Ship it**.

✔ The console ends with `✅ 1.0.1 is live in stall-prod` and `Finished: SUCCESS`. Check it yourself:
```bash
kubectl -n stall-prod get deploy,pods -o wide
helm history chai-stall -n stall-prod
curl -s localhost:5000/v2/chai-stall/tags/list
kubectl -n stall-prod port-forward svc/chai-stall 8090:80
```
Open http://localhost:8090: `version 1.0.1 · served by chai-stall-...`. Refresh a few times: the Pod name changes between 3 Pods (load balancing).

In the build page: **Build Artifacts → build-info.json** answers *"what exactly runs in production, and where did it come from?"* (version, image, digest, commit).

### 9.9 Continuous deployment, triggered by a push
Change the app, push, and do nothing else:
```bash
sed -i 's/"biscuit": 5}/"biscuit": 5, "vada": 8}/' app/app.py
grep -n '^MENU' app/app.py
git commit -am "feat: vada on the menu"
git push
```
✔ Within ~2 minutes Jenkins starts a build by itself (Poll SCM), and GitHub Actions starts a run at the same moment. After approval:
```bash
kubectl -n stall-prod port-forward svc/chai-stall 8090:80
# in another Git Bash window:
curl -s -X POST 'localhost:8090/order?item=vada'
```
✔ `{"ok": true, "item": "vada", "price_inr": 8, ...}`. Your `git push` reached production through two different CI systems.

Try **Build with Parameters** with `REQUIRE_APPROVAL` unticked: no pause at all. That is continuous **deployment**.

---

## 10. Break it on purpose

A pipeline you have never seen fail is a pipeline you cannot trust. Each break below targets a different gate. For each one: **predict** which stage goes red, push, **watch both CIs**, then **undo**:
```bash
git revert --no-edit HEAD
git push
```

### 10.1 A failing test → the *test* gate
```bash
cat >> app/tests/test_app.py <<'EOF'


class MenuTests(unittest.TestCase):
    def test_masala_dosa_is_on_the_menu(self):
        self.assertEqual(app.MENU.get("masala-dosa"), 40)
EOF
git commit -am "test: dosa should be on the menu"
git push
```
✔ Red at **Unit tests** (Jenkins) / **test** (Actions, all three Python versions) with `AssertionError: None != 40`. Nothing was built or deployed. *(Real-world name: test-first / TDD. Make it green by adding `"masala-dosa": 40` to `MENU` instead of reverting.)*

### 10.2 A leaked secret → the *secret scan* gate
```bash
printf '\nAPI_KEY = "AKIAABCDEFGHIJKLMNOP"\n' >> app/app.py
git commit -am "oops"
git push
```
✔ Red at **Secret scan**, which prints the line and `✖ possible secret(s) found`. ⚠ Lesson: a real key pushed to GitHub is already stolen (bots scan public repos within seconds). The gate stops it reaching an *image*, but you would still **rotate** the key. The real defence is *before* the push: see pre-commit hooks in [12.8](#128-shift-left-security).

### 10.3 An image that runs as root
```bash
sed -i '/^USER 10001/d' app/Dockerfile
git commit -am "drop the non-root user"
git push
```
✔ The image builds, is scanned and pushed, then **Deploy to staging** goes red after ~3 minutes (the timeout) with the evidence: `container has runAsNonRoot and image will run as root`, then `↩ rolling back`. Check `helm history chai-stall -n stall-staging`: a `failed` revision, then the rollback. Production never noticed.

### 10.4 A wrong image name
In the `Jenkinsfile`, change `PULL_REPO = 'localhost:30500/chai-stall'` to `'localhost:30500/chai-stal'`, commit, push.
✔ Jenkins builds and pushes fine (the push uses `PUSH_REPO`), then **Deploy to staging** goes red: `ErrImagePull` / `ImagePullBackOff` in the evidence. The cluster asked for an image that does not exist.

### 10.5 A broken chart → the *lint* gate
```bash
sed -i 's/replicas: {{ .Values.replicaCount }}/replicas: {{ .Values.replicaCount/' chart/chai-stall/templates/deployment.yaml
git commit -am "typo in the chart"
git push
```
✔ Red at **Helm lint** within seconds, before any image is built (`parse error ... unclosed action`).

### 10.6 A vulnerable image → the *scan* gate
In Jenkins, **Build with Parameters** with `SCAN_MODE=enforce`. With the current base image this usually passes. To see it fail, temporarily change the first line of `app/Dockerfile` to an old base image such as `FROM python:3.8-alpine3.15`, push, and build with `SCAN_MODE=enforce`.
✔ Red at **Scan image (Trivy)** with a table of CRITICAL CVEs. (GitHub Actions always enforces.) Revert afterwards.

### 10.7 A human says no
Run a build and, at **Approval**, click **Abort** (Jenkins) or **Reject** (GitHub *Review deployments*).
✔ Staging has the new version, production still has the old one.

### Rank the gates
| Break | Caught at | Cost |
|---|---|---|
| broken chart, failing test, secret | lint / test / secret scan | seconds, nothing built |
| vulnerable image | scan | a minute, nothing deployed |
| root image, wrong image name | deploy to staging | minutes, **no customer affected** |
| a bad idea | human approval | a person's time |

**The earlier the gate, the cheaper the mistake.** This is the whole philosophy of a CI/CD pipeline.

---

## 11. Jenkins vs GitHub Actions

| Concept | Jenkins (your `Jenkinsfile`) | GitHub Actions (your `ci-cd.yml`) |
|---|---|---|
| pipeline file | `Jenkinsfile` (Groovy) | `.github/workflows/*.yml` (YAML) |
| where it runs | your server (`agent any`) | GitHub's fresh VM per job (`runs-on:`) |
| trigger | Poll SCM / webhook | `on: push / pull_request / workflow_dispatch` |
| order | stages run top to bottom | jobs run in parallel unless `needs:` |
| parallel work | `parallel { }` | separate jobs, `strategy.matrix` |
| manual approval | `input` | `environment:` with required reviewers |
| secret | Credentials + `withCredentials` | `secrets.NAME` / `GITHUB_TOKEN` |
| pass a file along | the workspace (same machine) | `upload-artifact` / `download-artifact` |
| keep an artifact | `archiveArtifacts` | `actions/upload-artifact` |
| run with options | `parameters { }` → Build with Parameters | `workflow_dispatch: inputs:` |
| clean-up | `post { always { } }` | `if: always()` on a step |
| reuse | Shared Libraries | reusable workflows, composite actions |
| cost | your hardware, your maintenance | free minutes (public repos: free), zero maintenance |

**When teams pick which:** GitHub Actions when the code is on GitHub and the deploy targets are reachable from the internet (cloud). Jenkins when builds must run inside a private network, need special hardware, or the company has years of Jenkins jobs. Many companies run both, which is exactly why you learned both.

---

## 12. Level up: from working to pro

Do these in roughly this order. Each is a real skill employers ask about.

### 12.1 Branch protection + pull requests (the most important habit)
Repo → **Settings → Branches → Add rule** for `main`: *Require a pull request before merging*, *Require status checks to pass* (select `Unit tests (...)`, `Secret scan + Helm lint`, `Build, scan, smoke-test, publish`). From now on nobody (you included) pushes to `main` directly:
```bash
git switch -c feature/chai-latte
# ...change, commit...
git push -u origin feature/chai-latte
```
Open a pull request on GitHub: the checks run on it, the merge button stays grey until they are green. Merging deploys.

### 12.2 Jenkins: build agents and Configuration as Code
* **Agents:** the controller (the Jenkins UI) should *not* run builds. Add an agent (**Manage Jenkins → Nodes**), or install the **Kubernetes plugin** so each build gets its own Pod that is deleted afterwards. The original course does exactly that: read `course/app-repo/ci/pod.yaml` and `course/app-repo/Jenkinsfile`, where every stage runs in its own container (`python`, `kaniko`, `trivy`, `tools`).
* **No Docker socket in production:** build images with **Kaniko** or **BuildKit** (daemonless) instead of mounting `/var/run/docker.sock`, which is root on the host.
* **Jenkins Configuration as Code (JCasC):** the `configuration-as-code` plugin + a `jenkins.yaml` describing users, credentials and settings, so a new Jenkins is rebuilt from Git in minutes.
* **Job DSL / seed jobs:** jobs generated from code instead of clicked in the UI. See `course/app-repo/jenkins/jobs/*.groovy`.
* **Multibranch Pipeline:** one job that builds every branch and pull request automatically.
* **Shared Libraries:** reusable Groovy steps (`vars/deployHelm.groovy`) shared by many repos.

### 12.3 Webhooks instead of polling
For GitHub to reach your local Jenkins you need a public URL that forwards to `localhost:8080`, for example **smee.io** (made for this) or an ngrok/Cloudflare tunnel. Then: repo **Settings → Webhooks → Add webhook**, URL `https://<public-url>/github-webhook/`, content type `application/json`, event *Just the push event*; in the job tick **GitHub hook trigger for GITScm polling**. Builds start in seconds instead of up to 2 minutes.

### 12.4 Reusable GitHub workflows
`deploy-staging` and `deploy-production` are almost identical. Move them into `.github/workflows/deploy.yml` with `on: workflow_call: inputs: { environment, image, version }` and call it twice with `uses: ./.github/workflows/deploy.yml`. One place to fix, many callers (the GitHub version of a Jenkins Shared Library).

### 12.5 Caching and speed
* Docker layer cache in Actions: `docker/setup-buildx-action` + `docker/build-push-action` with `cache-from: type=gha` / `cache-to: type=gha,mode=max`.
* Trivy database cache (Jenkins already does it with the `trivy-cache` volume).
* Run independent jobs in parallel; measure with the run's timing view. Fast pipelines get used; slow ones get bypassed.

### 12.6 GitHub Actions deploying to a real cluster
Two professional patterns:
1. **Self-hosted runner** inside your network: repo **Settings → Actions → Runners → New self-hosted runner**, follow the Windows instructions on your PC. Then a job with `runs-on: self-hosted` can reach your Docker Desktop cluster:
   ```yaml
   deploy-local:
     needs: build
     if: github.ref == 'refs/heads/main'
     runs-on: self-hosted
     environment: local-prod
     defaults:
       run:
         shell: bash
     steps:
       - uses: actions/checkout@v5
       - uses: actions/download-artifact@v6
         with: { name: image }
       - run: |
           docker load -i image.tar
           docker tag ${{ needs.build.outputs.image }}:${{ needs.build.outputs.version }} localhost:5000/chai-stall:${{ needs.build.outputs.version }}
           docker push localhost:5000/chai-stall:${{ needs.build.outputs.version }}
           bash ci/scripts/deploy.sh prod localhost:30500/chai-stall ${{ needs.build.outputs.version }}
   ```
   ⚠ **Never** attach a self-hosted runner to a *public* repo without protection: a stranger's pull request could run code on your PC. Keep such jobs on `push` to `main` only, and set **Settings → Actions → General → Require approval for all external contributors**. Better: use a private repo for this.
2. **Cloud cluster + OIDC** (EKS / AKS / GKE): the workflow gets `permissions: id-token: write` and exchanges a short-lived GitHub token for cloud credentials (`aws-actions/configure-aws-credentials`, `azure/login`, `google-github-actions/auth`). **No long-lived kubeconfig or password stored anywhere.** This is the industry standard.

### 12.7 GitOps (Argo CD / Flux)
Instead of the pipeline pushing into the cluster, the pipeline only **commits the new image tag** to a "deployment" repo; **Argo CD**, running in the cluster, sees the commit and syncs the cluster to match Git. Benefits: Git is the audit log, rollback = `git revert`, the CI never holds cluster credentials. Try it: install Argo CD on Docker Desktop and point an Application at `chart/chai-stall`.

### 12.8 Shift-left security
* **pre-commit** hooks with **gitleaks** stop a secret *before* it leaves your laptop.
* **gitleaks** / **trufflehog** in CI instead of the 20-line `secret-scan.sh`.
* **SBOM** (Software Bill of Materials) with `syft`, **image signing** with `cosign`, and a cluster policy (Kyverno) that only admits signed images.
* **Dependabot** (Settings → Code security) keeps actions and base images updated.
* **Pin actions to a commit SHA** (`uses: actions/checkout@<40-char-sha>`) so a compromised tag cannot inject code.

### 12.9 Release strategies
`course/README.md` phase 5 is an excellent next lab: **rolling**, **recreate**, **blue/green** (two releases, a traffic switch) and **canary** (send 20% of traffic, measure errors, promote or roll back automatically). Its `Jenkinsfile` shows how the release stage picks a strategy by parameter.

### 12.10 Observe your deliveries
Measure the four **DORA metrics**: deployment frequency, lead time for changes (commit → production), change failure rate, time to restore. The app already exposes Prometheus `/metrics`; the course's next project (*See Everything*) adds Prometheus + Grafana and alerts on failing releases.

### 12.11 Pro checklist for every pipeline you build
- [ ] Runs on every pull request; deploys only from `main`
- [ ] Fails fast: cheapest checks first
- [ ] Builds the artifact **once**, deploys the same artifact everywhere
- [ ] Versioned, traceable artifact (tag + digest + commit)
- [ ] Secrets only from the CI's secret store, least-privilege tokens, short-lived where possible
- [ ] Health checks and automatic rollback on deploy
- [ ] A human gate (or automated analysis) before production
- [ ] Idempotent: re-running a stage is safe
- [ ] Logic in scripts in the repo, runnable by hand; the CI file stays thin
- [ ] You have seen every gate fail on purpose

---

## 13. Clean up
```bash
# the app releases
helm uninstall chai-stall -n stall-staging
helm uninstall chai-stall -n stall-prod
# namespaces and registry
kubectl delete -f k8s/namespaces.yaml -f k8s/registry.yaml
# Jenkins (add -v to ALSO delete its data: jobs, credentials, history)
docker compose -f jenkins/docker-compose.yml down
# leftover local images
docker image prune -f
```
GitHub: **Settings → Environments** and **Packages** can be deleted from the web UI; deleting the repo removes everything.

---

## 14. Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `kubectl get nodes` fails | Kubernetes is off: Docker Desktop → Settings → Kubernetes → Enable, wait for the green light. |
| Pod `ErrImageNeverPull` / `ImagePullBackOff` for `chai-stall:...` | The cluster cannot see your local images. Push to `localhost:5000`, deploy with `localhost:30500/...` (section 5). |
| `docker push localhost:5000/...` → connection refused | Registry not running: `kubectl -n registry get pods,svc`; re-apply `k8s/registry.yaml`. |
| registry lost its images | It uses `emptyDir`: a restarted Pod is empty. Just run the pipeline again. |
| `$'\r': command not found` in a script | Windows line endings. Add `.gitattributes` (7.2), then `git add --renormalize . && git commit -m "normalize line endings"`. |
| Jenkins: `permission denied ... docker.sock` | The container is not running as root: check `user: root` in the compose file, then `docker compose -f jenkins/docker-compose.yml up -d`. |
| Jenkins: `No such DSL method 'ansiColor'` / `timestamps` | A plugin is missing: check `jenkins/plugins.txt`, rebuild with `--build`, or install it from **Manage Jenkins → Plugins**. |
| Jenkins: `ERROR: Could not find credentials entry with ID 'kubeconfig'` | The credential ID must be exactly `kubeconfig` (9.5 step 4). |
| Jenkins kubectl: `connection refused` / `i/o timeout` | Wrong port, or Docker Desktop restarted and the API port changed. Redo 9.5 steps 1–4 (update the credential with the new file). |
| Jenkins kubectl: `x509: certificate is valid for ..., not host.docker.internal` | Use one of the names the error lists in `--tls-server-name=...` (9.5 step 2). Last resort, **lab only**: `kubectl --kubeconfig jenkins/kubeconfig config unset clusters.docker-desktop.certificate-authority-data` then `kubectl --kubeconfig jenkins/kubeconfig config set-cluster docker-desktop --insecure-skip-tls-verify=true`. |
| Jenkins shows "Build Now", not "Build with Parameters" | Normal until the first build has run once. |
| Jenkins never starts a build after a push | Poll SCM not ticked, or the repo URL/branch is wrong. Check **the job → Git Polling Log**. |
| Trivy stage fails: cannot download the vulnerability DB | Network / rate limit. Re-run, or use `SCAN_MODE=report`. |
| `Deploy to staging` red after 3 minutes | Read the `────` evidence sections above `↩ rolling back`: `runAsNonRoot` (root image), `ErrImagePull` (wrong name/tag), `CrashLoopBackOff` (the app crashes: read its logs), `Insufficient memory` (give Docker Desktop more). |
| GitHub Actions: `denied: permission_denied` on GHCR push | The `build` job needs `permissions: packages: write`; also check **Settings → Actions → General → Workflow permissions**. |
| GitHub Actions: no "Waiting for review" | Required reviewers not set on the `production` environment (8.5), or the repo is private on a free plan. |
| GitHub Actions: warning that an action version is deprecated | Bump the major version (`@v5` → `@v6`); the action's GitHub page lists the latest. |
| `deploy.sh: namespace stall-staging does not exist` | `kubectl apply -f k8s/namespaces.yaml`. |

---

## 15. Definition of done
- [ ] I ran test → build → smoke test → lint → deploy **by hand** before automating it
- [ ] My repo is on GitHub with `.gitignore` and `.gitattributes`, and no secret is committed
- [ ] GitHub Actions: green run, artifacts downloaded, image in GHCR, production approved by me
- [ ] Jenkins: running in Docker, `kubeconfig` stored as a credential, green build, I pressed **Ship it**
- [ ] A `git push` reached production in my local cluster without me typing a deploy command
- [ ] I broke the pipeline 7 ways and can say which gate caught each break and why that order matters
- [ ] I can fill the Jenkins vs GitHub Actions table from memory
- [ ] I did at least three items from "Level up" (start with 12.1 branch protection)
