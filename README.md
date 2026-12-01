# Ship It: Chai Stall CI/CD

CI/CD pipelines for a small Python web app (Chai Stall) using **GitHub Actions** and **Jenkins**, with automated build and deployment stages to Kubernetes.

## Pipeline

```
Checkout → Unit tests → Secret scan + Helm lint → Build image → Trivy scan
→ Smoke test → Push image → Deploy to staging → Approval → Deploy to production
```

Every push to `main` triggers both pipelines. Production deploys wait for a manual approval.

## Project layout

| Path | What it is |
|---|---|
| `app/` | Python app, unit tests and Dockerfile |
| `chart/chai-stall/` | Helm chart (staging and prod values) |
| `ci/scripts/` | Deploy, diagnose and secret-scan scripts shared by both pipelines |
| `.github/workflows/ci-cd.yml` | GitHub Actions pipeline |
| `Jenkinsfile` | Jenkins pipeline |
| `jenkins/` | Docker setup for running Jenkins locally |
| `k8s/` | Namespaces and the in-cluster image registry |
| `guide.md` | Step-by-step guide to build all of this |

## Tools

Docker Desktop (Kubernetes) · Helm · GitHub Actions · Jenkins · Trivy · Python 3

## Quick start

```bash
# run the tests
cd app && python -m unittest discover -s tests -v

# build and run the image
docker build -t chai-stall:dev app
docker run -p 8085:8080 chai-stall:dev
```

To set up the Jenkins and GitHub Actions pipelines, follow [guide.md](guide.md).

## Credit

Based on the ship-it project from [docker-k8s-zero-to-hero](https://github.com/vellankikoti/docker-k8s-zero-to-hero).
