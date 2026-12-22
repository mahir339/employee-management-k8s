# Week 2 – Kubernetes on kind (Employee Management, Variant A)

Tasks K-1 … K-6, implemented with plain YAML (no Helm) on a local 3-node kind cluster.
Captured output for every "Done When" check is in [`docs/evidence/`](../docs/evidence/).

## Results

| Task | Done When | Result | Evidence |
|---|---|---|---|
| K-1 | 3 Ready nodes; Ingress answers on localhost | `emp-week2-control-plane`, `-worker`, `-worker2` all **Ready** (v1.37.0); `curl localhost:8080` → ingress-nginx 404 default backend | [k1.txt](../docs/evidence/k1.txt) |
| K-2 | diagram + YAML; pod self-heals; broken probe restarts | deleted `backend-…-9654t`, ReplicaSet created `backend-…-fjf52` within 3s; `probe-demo` → *Liveness probe failed … will be restarted*, RESTARTS 1 after 75s | [k2.txt](../docs/evidence/k2.txt) |
| K-3 | data survives pod delete | marker row in MySQL + key in Redis written, `mysql-0`/`redis-0` deleted (new pod UIDs), both values read back from PVCs | [k3.txt](../docs/evidence/k3.txt) |
| K-4 | reachable via `*.localtest.me` | UI 200 at `emp.localtest.me:8080`, API at `/api` and `api.emp.localtest.me:8080`, create/delete through Ingress, Redis `X-Cache: MISS → HIT` | [k4.txt](../docs/evidence/k4.txt) |
| K-5 | load test triggers HPA; rollback shown | k6 (40 VUs, 75,754 req, 0% errors): CPU 5% → 500% of request, HPA **2 → 4 → 6**; rolling update 1.0.0 → 1.1.0; bad 1.2.0 stuck in `ErrImagePull` while old pods served; `rollout undo` → 1.1.0; PDB refused the 6th eviction (`TooManyRequests`) | [k5.txt](../docs/evidence/k5.txt) |
| K-6 | Job completes; CronJob history visible | `db-migrate` **Complete 1/1** (3 versioned migrations); CronJob ran `mysql-backup-29965690`, `-29965691` (+1 manual), dumps on PVC `mysql-backups` | [k6.txt](../docs/evidence/k6.txt) |

## Architecture

```mermaid
flowchart LR
    user([Browser / curl]) -->|"emp.localtest.me:8080<br/>api.emp.localtest.me:8080"| hp["host :8080 / :8443<br/>(kind extraPortMappings → node :80/:443)"]
    hp --> ing

    subgraph kind["kind cluster emp-week2 — 1 control-plane + 2 workers"]
      ing["ingress-nginx<br/>(control-plane, ingress-ready=true)"]
      ms["metrics-server"]

      subgraph ns["namespace: employee-mgmt"]
        ingr{{"Ingress employee-mgmt"}}
        fsvc["Service frontend :80"] --> fe["Deployment frontend ×2<br/>nginx :8080 (React SPA)"]
        bsvc["Service backend :8000"] --> be["Deployment backend ×2..6<br/>FastAPI :8000"]
        hpa["HPA backend<br/>CPU 50%, 2–6"] -.scales.-> be
        pdb["PDB backend / frontend<br/>minAvailable 1"] -.protects.-> be
        cm[("ConfigMap app-config")] -.env.-> be
        sec[("Secret db-credentials")] -.env.-> be

        be -->|SQL| my["StatefulSet mysql-0<br/>mysql:8.4"]
        be -->|cache| rd["StatefulSet redis-0<br/>redis:7.4 AOF"]
        my --- pvm[("PVC data-mysql-0 2Gi<br/>sc: standard")]
        rd --- pvr[("PVC data-redis-0 1Gi")]

        job["Job db-migrate<br/>(migrate.py)"] -->|schema + seed| my
        cron["CronJob mysql-backup<br/>02:00 nightly"] -->|mysqldump| my
        cron --- pvb[("PVC mysql-backups 1Gi")]
      end

      ing --> ingr
      ingr -->|"emp.localtest.me /"| fsvc
      ingr -->|"emp.localtest.me /api<br/>api.emp.localtest.me /"| bsvc
      ms -.metrics.-> hpa
    end
```

Request path: `emp.localtest.me` resolves to `127.0.0.1` → kind host port 8080 → ingress-nginx
(hostPort 80 on the control-plane node) → `/api/*` goes to the backend Service, everything else to the frontend.
Because UI and API share one host, the SPA calls a relative `/api/employees` (no CORS, no hardcoded IP).

## Isolation from the existing `devops-store` cluster

| Concern | What was done |
|---|---|
| Host ports 80/443 already used by `devops-store` | container 80/443 published on **host 8080/8443** |
| `kind create` normally switches your current context | cluster uses its own kubeconfig: `.kube/emp-week2.kubeconfig` (git-ignored); `~/.kube/config` untouched |
| Separate everything else | cluster name `emp-week2`, own Docker containers, own namespace `employee-mgmt` |

Always `source scripts/env.sh` first; it sets `KUBECONFIG` for this cluster only.

## File map

| Path | Purpose | Task |
|---|---|---|
| `k8s/kind/kind-config.yaml` | 3 nodes, `ingress-ready` label, extraPortMappings | K-1 |
| `k8s/base/00-namespace.yaml` | Namespace | K-2 |
| `k8s/base/10-config.yaml` | ConfigMap `app-config` | K-2 |
| `scripts/create-secret.sh` | Secret `db-credentials`, random passwords, never committed (shape: `k8s/examples/`) | K-2 |
| `k8s/base/20-mysql.yaml` | headless Service + StatefulSet + volumeClaimTemplate | K-3 |
| `k8s/base/21-redis.yaml` | headless Service + StatefulSet (AOF) + volumeClaimTemplate | K-3 |
| `k8s/base/30-backend.yaml` | Deployment (startup/liveness/readiness probes, requests/limits, non-root, RO rootfs) + Service | K-2/K-4 |
| `k8s/base/31-frontend.yaml` | Deployment + Service | K-2/K-4 |
| `k8s/base/40-ingress.yaml` | Ingress for `emp.localtest.me` and `api.emp.localtest.me` | K-4 |
| `k8s/base/50-scaling.yaml` | HPA (CPU) + 2 × PodDisruptionBudget | K-5 |
| `k8s/base/60-jobs.yaml` | Job `db-migrate`, PVC `mysql-backups`, CronJob `mysql-backup` | K-6 |
| `k8s/demos/broken-liveness.yaml` | pod with a probe that always fails | K-2 |
| `k8s/demos/k6-loadtest.yaml` | in-cluster k6 load Job | K-5 |
| `scripts/*.sh` | one script per task; each prints its own proof | all |

### Probe design (backend)

| Probe | Endpoint | Why |
|---|---|---|
| startupProbe | `GET /health`, 2s × 30 | slow boot can't trigger liveness kills |
| livenessProbe | `GET /health` | process only; **no** DB check, so a DB outage doesn't restart every API pod |
| readinessProbe | `GET /ready` | checks MySQL + Redis; pod leaves the Service endpoints if either is down |

## Run it from scratch (Ubuntu / WSL)

```bash
cd ~/k8s-week2-employee-mgmt/employee-management
source scripts/env.sh

./scripts/k1-cluster.sh                       # K-1 cluster + ingress-nginx v1.12.1 + metrics-server v0.7.2
./scripts/build-images.sh 1.0.0               # build + side-load images into the kind nodes
./scripts/build-images.sh 1.1.0               # second version for the rolling-update demo
./scripts/load-images.sh grafana/k6:2.4.0     # load generator image
./scripts/k4-deploy.sh                        # K-2/3/4/6 manifests in dependency order

./scripts/k4-verify.sh   # K-4  Ingress hostnames + CRUD
./scripts/k2-demo.sh     # K-2  self-heal + broken probe restarts
./scripts/k3-demo.sh     # K-3  data survives pod delete
./scripts/k5-demo.sh     # K-5  HPA under load, rolling update, rollout undo, PDB
./scripts/k6-demo.sh     # K-6  Job complete + CronJob run history

# tear down ONLY this cluster
kind delete cluster --name emp-week2 --kubeconfig .kube/emp-week2.kubeconfig
```

Open in a Windows browser: <http://emp.localtest.me:8080> (WSL forwards localhost ports).

## Changes made to the application

The original app kept employees in a Python list and the UI called `http://127.0.0.1:8000`,
which can't work behind an Ingress. Changes:

* `backend/main.py`: storage moved to **MySQL** (PyMySQL), list endpoint read-through cached in **Redis**
  (`X-Cache: HIT|MISS` header), config from env (ConfigMap/Secret), new `/ready` and `/api/version`.
* `backend/migrate.py`: new, versioned, idempotent schema + seed migration, run by the `db-migrate` Job.
* `backend/requirements.txt`: added `PyMySQL`, `redis`, `cryptography` (MySQL 8 `caching_sha2_password`).
* `backend/Dockerfile`: the pinned Alpine build deps (`libffi-dev=3.8.2-r0`, …) no longer exist in
  the Alpine mirror, so the image didn't build. All deps have musl wheels, so the compiler stage was
  removed (`pip install --only-binary=:all:`). Added `APP_VERSION` build-arg.
* `frontend/src/api/employees.ts`: relative `/api/employees` (overridable with `VITE_API_BASE`).

## Notes / gotchas hit

* `kind load docker-image` fails with *"content digest … not found"* for images whose index carries
  attestation/other-platform manifests (BuildKit default). `scripts/load-images.sh` streams
  `docker save --platform linux/amd64` into each node's containerd instead.
* `mysql-backups` PVC stays `Pending` until the first backup pod runs. That's expected with
  `WaitForFirstConsumer` on the `standard` (local-path) StorageClass.
* No passwords are committed. `scripts/create-secret.sh` generates them in-cluster; for a shared
  environment use Sealed Secrets or External Secrets instead.
* `kubectl rollout undo` warns that the `last-applied-configuration` annotation is now stale. After a
  rollback, fix the image tag in `30-backend.yaml` too, so the next `kubectl apply` doesn't redeploy the bad version.
