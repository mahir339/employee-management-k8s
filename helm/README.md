# G-1: Helm chart for Employee Management (Variant M)

The Week 2 Kubernetes YAML in [`k8s/base`](../k8s/base) (K-2 to K-6) packaged as **one Helm
chart**, [`employee-mgmt/`](employee-mgmt), with one values file per environment (dev, stg, prod).

**Done When:** clean `helm template` output, and the trade-offs between Helm and Kustomize
explained (see the end of this file). Evidence is in [`docs/evidence/`](docs/evidence).

**Status: done.** 15 templates render 16 objects. `helm lint --strict` passes for the
defaults, dev, stg and prod. The default render matches the Week 2 YAML for 15 of 16 objects
(the backend leaves out `replicas` on purpose), and the API server accepts all 16 (server-side
dry run). The dev values were also **really installed**, used through their own Ingress host,
upgraded, rolled back and uninstalled. Gitleaks: no leaks.

## Why Helm

The `k8s/base` YAML has fixed values: 2 replicas, one image tag, one namespace, one set of host
names. Dev, staging and prod need different values. Copying the YAML three times would give
three copies that drift apart.

Helm keeps **one set of templates** with blanks (`{{ ... }}`) and a small **values file per
environment** that fills them in. `helm template` turns them into normal Kubernetes YAML.

## Layout

```
helm/
├── employee-mgmt/                 # the chart
│   ├── Chart.yaml                 # name, chart version (0.1.0), app version (1.0.0)
│   ├── values.yaml                # defaults = the Week 2 setup
│   ├── values-dev.yaml            # only what differs in dev
│   ├── values-stg.yaml            # only what differs in stg
│   ├── values-prod.yaml           # only what differs in prod
│   ├── .helmignore                # editor/OS files are not part of the chart
│   └── templates/
│       ├── _helpers.tpl           # shared labels, config checksum, image name
│       ├── NOTES.txt              # printed after install: URLs + the Secret reminder
│       ├── configmap.yaml         # app-config (DB/Redis hosts, cache TTL, CORS)
│       ├── mysql-*.yaml           # headless Service + StatefulSet with PVC
│       ├── redis-*.yaml           # headless Service + StatefulSet with PVC
│       ├── backend-*.yaml         # Deployment + Service
│       ├── frontend-*.yaml        # Deployment + Service
│       ├── ingress.yaml           # UI host (+ /api) and API host
│       ├── hpa.yaml               # backend autoscaling
│       ├── pdb.yaml               # PodDisruptionBudgets for backend + frontend
│       ├── migrate-job.yaml       # Job db-migrate
│       └── backup-*.yaml          # backup PVC + nightly CronJob
├── compare-with-k8s.py            # compares the render with k8s/base, object by object
├── verify.sh                      # lint + render + compare + dry run, saves the evidence
├── try-dev.sh                     # real install of dev: test, upgrade, rollback, uninstall
└── docs/evidence/                 # output of verify.sh and try-dev.sh
```

Not in the chart, on purpose:

| Left out | Why |
|---|---|
| Namespace | Each environment gets its own namespace from `helm install -n ...` (or, from G-3, the Argo CD Application with `CreateNamespace=true`). |
| Secret `db-credentials` | A chart lives in Git, and Git must never hold passwords (Gitleaks). `NS=<namespace> ./scripts/create-secret.sh` creates it with random passwords before the first install; the templates only refer to it by name. |
| k6 load test, broken-probe pod | One-off Week 2 demos (`k8s/demos/`), not part of the app. |

## How to use it

Run from the repo root (`source scripts/env.sh` first, so kubectl/helm use the emp-week2 cluster).

```bash
# check the chart (default values, then each environment)
helm lint --strict helm/employee-mgmt
helm lint --strict helm/employee-mgmt -f helm/employee-mgmt/values-prod.yaml

# see the final YAML for one environment (nothing touches the cluster)
helm template employee-mgmt helm/employee-mgmt -n employee-mgmt-dev -f helm/employee-mgmt/values-dev.yaml

# only one file
helm template employee-mgmt helm/employee-mgmt -s templates/backend-deployment.yaml

# all checks + evidence files
./helm/verify.sh

# install for real (dev), then upgrade/rollback/uninstall
./helm/try-dev.sh
```

`-f values-dev.yaml` is merged **on top of** `values.yaml`: maps are merged key by key,
lists are replaced as a whole, and `--set` wins over both.

**Since G-3:** the deployed environments take their values from the GitOps repo
([`employee-management-gitops/envs/<env>/values.yaml`](https://github.com/mahir339/employee-management-gitops)),
through multi-source Argo CD Applications. The `values-<env>.yaml` files here are kept for
`verify.sh` (lint and render locally); change real environments in the GitOps repo.

## What changes per environment

| Setting | default (= Week 2) | dev | stg | prod |
|---|---|---|---|---|
| Namespace (`-n`) | `employee-mgmt` | `employee-mgmt-dev` | `employee-mgmt-stg` | `employee-mgmt-prod` |
| Hosts (`:8080` on kind) | `emp` / `api.emp` `.localtest.me` | `*.dev.localtest.me` | `*.stg.localtest.me` | `emp` / `api.emp` `.localtest.me` |
| backend | HPA 2-6 | 1 pod, no HPA | HPA 2-4 | HPA 3-8 |
| backend CPU/memory request, limit | 100m/128Mi, 500m/256Mi | same | same | 200m/256Mi, 1/512Mi |
| frontend | 2 | 1 | 2 | 3 |
| PodDisruptionBudgets | yes | no (1 pod each) | yes | yes |
| Redis cache TTL | 30s | 5s | 30s | 60s |
| CORS origins | UI host + `localhost:5173` | dev host + `localhost:5173` | stg host | prod host only |
| MySQL volume | 2Gi | 1Gi | 2Gi | 5Gi |
| Nightly backup | 02:00, keep 7 | **off** | 03:00, keep 3 | 02:00, keep 14, 5Gi |
| Objects rendered | 16 | 11 | 16 | 16 |

Each environment needs its own host names because two Ingresses in one cluster can't claim
the same host. The UI host appears in 2 places that must match: `ingress.hosts.app` and
`backend.config.corsAllowedOrigins`. Prod uses the same hosts as the Week 2 setup, so the
two can't run side by side: prod replaces the hand-applied `employee-mgmt` namespace when
Argo CD takes over (G-3).

## Design decisions

| Decision | Why |
|---|---|
| **One shared `image.tag`** for backend and frontend | CI builds both from the same commit. In G-5, CI changes one line per environment to release. |
| Only environment-dependent things are values | Replicas, image, resources, hosts, sizes, schedules. Probes, ports and security settings describe how the app works, so they stay fixed in the templates. Less to read, less to break. |
| `namespace: {{ .Release.Namespace }}` | The same chart goes into any namespace; nothing is hard-coded. The DB/Redis host names in the ConfigMap are built from it too (`mysql-0.mysql.<namespace>.svc.cluster.local`). |
| Shared labels in `_helpers.tpl` | `part-of`, `managed-by: Helm` and `helm.sh/chart: employee-mgmt-0.1.0` on every object, written once. |
| Those labels are **not** on pods or selectors | Week 2 selectors (`app: backend` ...) are kept as they are. A pod-template change restarts the pods, so a chart version bump would restart everything, and a Deployment's selector can't be changed after creation at all. |
| No `replicas` when autoscaling is on | The HPA owns the replica count. If the chart also set it, every upgrade (and Argo CD self-heal in G-3) would reset it and fight the HPA. This is the only difference from `k8s/base`. |
| `checksum/config` annotation on backend pods | Pods read `app-config` only at start (env vars). The annotation is a hash of the ConfigMap data, so a config change changes the pod template and Kubernetes rolls the pods. Proven in `g1-try-dev.txt`: `cacheTtlSeconds` 5 → 15 rolled the backend. Not on MySQL: it reads its config only when it initialises an empty volume. |
| `if` around optional parts | Ingress, HPA, PDBs, migration and backups can be switched off per environment (dev turns off 5 objects). |
| `range` in `pdb.yaml`, `join` for CORS | One PDB block for both apps; the CORS list is a real YAML list in values, joined into the comma string the app expects. |
| Backup PVC keeps itself | `helm.sh/resource-policy: keep` and Argo CD `Delete=false`: uninstalling or pruning the app must never delete the backups. |
| `quote` on hosts, images, ConfigMap values | Values such as `30`, `3306` or `true` would otherwise become numbers or booleans; ConfigMap data must be strings. |

## Proof that the chart matches Week 2

[`docs/evidence/g1-compare-with-k8s.txt`](docs/evidence/g1-compare-with-k8s.txt): the default
render has the same 16 objects as `k8s/base` (the Namespace comes from `-n`). 15 are identical;
the backend Deployment differs only by the missing `replicas` (see above). The labels and
annotations the chart adds on purpose are ignored in that comparison.

[`docs/evidence/g1-dry-run-server.txt`](docs/evidence/g1-dry-run-server.txt): the API server
accepts all 16 objects against the running Week 2 namespace (server-side dry run, nothing changed).

[`docs/evidence/g1-try-dev.txt`](docs/evidence/g1-try-dev.txt): real `helm install` of the dev
values into `employee-mgmt-dev`: 5 pods Ready, migration Job complete, UI and API answering on
`emp.dev.localtest.me:8080` / `api.emp.dev.localtest.me:8080`, a config-only `helm upgrade`
rolling the backend, `helm rollback 1`, then uninstall.

Rendered output per environment: [`g1-template-dev.yaml`](docs/evidence/g1-template-dev.yaml),
[`g1-template-stg.yaml`](docs/evidence/g1-template-stg.yaml),
[`g1-template-prod.yaml`](docs/evidence/g1-template-prod.yaml). Lint: [`g1-lint.txt`](docs/evidence/g1-lint.txt).

## Known limits (handled in later tasks)

- **Migration Job** is a plain Job, like K-6. A Job's pod template can't be changed, so a new
  image tag needs the old Job deleted first. G-7 turns it into an Argo CD PreSync hook, which
  re-creates it on every sync and runs it before the app pods.
- **Secrets per environment**: `create-secret.sh` must run once per namespace (dev, stg, prod)
  before the first sync (G-3).
- **Images** are local tags side-loaded into kind. G-5 switches `image.backend`/`image.frontend`
  to GHCR and bumps `image.tag` to the commit SHA.

## Template syntax used in this chart

| Syntax | Meaning | Example |
|---|---|---|
| `{{ .Values.x }}` | Read a value from the values files | `replicas: {{ .Values.frontend.replicaCount }}` |
| `{{ .Release.Namespace }}` | The namespace given with `-n` (or by Argo CD) | `namespace: {{ .Release.Namespace }}` |
| `{{ .Chart.Name }}` / `.Chart.Version` | From `Chart.yaml` | `helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}` |
| `{{- ... }}` / `{{ ... -}}` | Remove the spaces and newline on that side of the tag | `{{- include ... }}` leaves no blank line |
| `\| quote` | Wrap the value in `"..."` so it stays a string | `host: {{ .Values.ingress.hosts.app \| quote }}` |
| `\| toYaml \| nindent N` | Turn a map from values into YAML, new line, indent N spaces | `{{- toYaml .Values.backend.resources \| nindent 12 }}` |
| `define` / `include` | Write a block once in `_helpers.tpl`, use it anywhere | `{{- include "employee-mgmt.labels" . \| nindent 4 }}` |
| `if` / `if not` / `end` | Make a block only when a condition is true / false | `{{- if not .Values.backend.autoscaling.enabled }}` |
| `with` | Shorten a path: inside, `.` is that value | `{{- with .Values.backend.autoscaling }}` in `hpa.yaml` |
| `range` + `list` | Loop over a list built in the template | `range $name := list "backend" "frontend"` |
| `$` | The chart root, needed inside `range`/`with` where `.` changed | `{{ $.Release.Namespace }}` |
| `printf`, `join`, `add1` | Build strings / numbers | `tail -n +{{ add1 .Values.backup.keep }}` |
| `fromYaml` / `sha256sum` | Parse rendered YAML / make a fingerprint | the `employee-mgmt.configChecksum` helper |
| `{{/* ... */}}` | Comment that never reaches the output | top of `_helpers.tpl` |

## How a release flows through the chart

1. CI builds both images from one commit and pushes them tagged with the SHA (G-5).
2. The new tag is written to `image.tag` in the environment's values file.
3. `helm template` (or Argo CD, from G-3) renders the chart with that values file.
4. The Deployments get the new image; the rolling update (`maxSurge: 1`, `maxUnavailable: 0`)
   replaces pods one by one, so the app keeps serving.
5. If only `app-config` changed, `checksum/config` changes and the backend pods roll the same way.

## Helm vs Kustomize

Both solve "same app, different environments". They do it in opposite ways.

| | Helm (this chart) | Kustomize (Variant A) |
|---|---|---|
| How it works | **Templates**: YAML with `{{ }}` blanks, filled from values files | **Patches**: plain YAML base, each overlay patches it |
| Files you read | Templates are not valid YAML until rendered | Every file is valid, plain Kubernetes YAML |
| Logic | `if`, `range`, functions, helpers | None, on purpose |
| Optional parts (dev: no HPA/PDB/backup) | One `if` per part, switched by a value | A delete patch per object in the overlay |
| Config change → pod restart | Hand-written `checksum/config` annotation | Built in: `configMapGenerator` adds a content hash to the name |
| Tooling | Separate `helm` CLI | Built into kubectl (`kubectl apply -k`) |
| Packaging | Versioned chart (`version: 0.1.0`), repos, dependencies | No packaging or versions |
| Install, upgrade, rollback | `helm install/upgrade/rollback`, release history | Just `kubectl apply` |
| Third-party apps | Standard (ingress-nginx, Argo CD, Prometheus ship charts) | Rare |
| Typical mistake | Wrong indentation (`nindent`), too much logic | Many overlapping patches, hard to see the final result |
| Argo CD | Supported (runs `helm template`) | Supported (runs `kustomize build`) |

**When to pick which:**
- **Helm** when the app is configured in many ways, shared with others, or needs versioned
  releases. It's also the format most third-party software comes in.
- **Kustomize** for your own manifests with small per-environment changes, when you want
  every file to stay plain YAML.
- They also work together: Kustomize can render a Helm chart and patch the result.

**For this project** Helm fits: 16 objects with several per-environment settings (hosts, HPA
on/off, PDBs on/off, backups on/off, sizes), parts that switch on and off (an `if` in Helm,
but a separate patch per object in Kustomize), and one shared image tag that CI bumps in G-5.

**What Helm costs us:** the templates are harder to read than plain YAML, and with Argo CD
Helm is only the renderer: `helm list`, `helm history` and `helm rollback` don't apply,
because rollback becomes a Git revert.
