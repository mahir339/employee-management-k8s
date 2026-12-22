# Employee Management on Kubernetes (kind)

React + FastAPI employee directory backed by MySQL and Redis, deployed on a local
3-node kind cluster with plain Kubernetes YAML.

* `frontend/`: React (Vite, Tailwind) SPA served by unprivileged nginx
* `backend/`: FastAPI API (MySQL storage, Redis cache) + `migrate.py`
* `k8s/`: kind config and all manifests. **Start at [k8s/README.md](k8s/README.md)** for the
  architecture diagram, how to run, and Week 2 task results (K-1 to K-6)
* `scripts/`: one script per task
* `docs/evidence/`: captured command output proving each task

Quick start (Ubuntu / WSL, needs docker, kind, kubectl):

```bash
source scripts/env.sh
./scripts/k1-cluster.sh && ./scripts/build-images.sh 1.0.0 && ./scripts/k4-deploy.sh
# open http://emp.localtest.me:8080
```
