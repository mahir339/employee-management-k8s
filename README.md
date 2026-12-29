# Employee Management on Kubernetes (kind)

React + FastAPI employee directory backed by MySQL and Redis, deployed on a local
3-node kind cluster.

* `frontend/`: React (Vite, Tailwind) SPA served by unprivileged nginx
* `backend/`: FastAPI API (MySQL storage, Redis cache) + `migrate.py`
* `k8s/`: kind config and the Week 2 plain-YAML manifests. **[k8s/README.md](k8s/README.md)**:
  architecture diagram, how to run, Week 2 results (K-1 to K-6)
* `helm/`: the Week 3 Helm chart with dev/stg/prod values. **[helm/README.md](helm/README.md)**
* `argocd/`: Argo CD install notes, Ingress, reconcile loop (G-2). **[argocd/README.md](argocd/README.md)**
* `.github/workflows/ci-gitops.yml`: G-5 CI (tests, Trivy scan, GHCR push, deploy PR in the GitOps repo). **[docs/g5-ci-gitops.md](docs/g5-ci-gitops.md)**
* `backend/tests/`, `frontend/src/**/*.test.ts(x)`: unit tests run by CI (pytest, vitest)
* `scripts/`: one script per task
* `docs/evidence/`, `helm/docs/evidence/`: captured command output proving each task

## Week 2: Kubernetes by hand

| Task | What | Status | Where |
|---|---|---|---|
| K-1 to K-6 | kind cluster, core objects, StatefulSets, app via Ingress, HPA/rollout/PDB, Job/CronJob | Done | [`k8s/`](k8s/README.md) |

Since G-3 (2026-12-23) the hand-applied Week 2 namespace `employee-mgmt` is gone: Argo CD now runs
dev, stg and prod (`employee-mgmt-dev|stg|prod`), and prod took over `emp.localtest.me`.
`./scripts/k4-deploy.sh` can still recreate the Week 2 setup on a cluster without the Argo CD prod app.

Since G-4 (2026-12-25) there is a second cluster, **`emp-g4`**, bootstrapped entirely from the GitOps
repo (ingress-nginx, metrics-server and the dev app via one ApplicationSet). It uses the same host
ports 8080/8443 as `emp-week2`, so only one of the two runs at a time. The scripts pick the cluster
from `CLUSTER` (default `emp-week2`): `CLUSTER=emp-g4 source scripts/env.sh`.

## Week 3: Helm, GitOps with Argo CD and Argo Rollouts (Variant M)

| Task | What | Status | Where |
|---|---|---|---|
| G-1 | Helm chart with environment-specific values | Done | [`helm/`](helm/README.md) |
| G-2 | Argo CD on kind, UI via Ingress, admin password rotated, CLI login | Done | [`argocd/`](argocd/README.md) |
| G-3 | Separate GitOps repo with one Argo CD Application per environment | Done | [`employee-management-gitops`](https://github.com/mahir339/employee-management-gitops) |
| G-4 | Add-ons + app bootstrapped by an ApplicationSet (List generator) | Done | [`employee-management-gitops`: G-4](https://github.com/mahir339/employee-management-gitops#g-4-cluster-bootstrap-with-an-applicationset) |
| G-5 | GitHub Actions: build, test, scan, push to GHCR, PR to bump the GitOps tag | Done | [`docs/g5-ci-gitops.md`](docs/g5-ci-gitops.md), [`.github/workflows/ci-gitops.yml`](.github/workflows/ci-gitops.yml), demo in [`employee-management-gitops`: G-5](https://github.com/mahir339/employee-management-gitops#g-5-ci-opens-the-deploy-pr-merge-deploys) |
| G-6 | Argo Rollouts Blue-Green with preview service and manual promotion | To do | |
| G-7 | DB migration as a PreSync hook | To do | |

Before every push: `docker run --rm -v "$PWD:/repo:ro" ghcr.io/gitleaks/gitleaks:latest git /repo --redact`
must report "no leaks found".

## Quick start (Ubuntu / WSL, needs docker, kind, kubectl, helm)

```bash
source scripts/env.sh
./scripts/k1-cluster.sh && ./scripts/build-images.sh 1.0.0

# Week 2, plain YAML
./scripts/k4-deploy.sh                       # http://emp.localtest.me:8080

# Week 3, Helm (dev)
./helm/verify.sh                             # lint + render + compare + dry run
./helm/try-dev.sh                            # real install into employee-mgmt-dev
```
