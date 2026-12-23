# G-2: Argo CD on kind (Variant M)

**Task:** install Argo CD on kind, expose the UI through an Ingress, rotate the admin password
and log in with the CLI.
**Done When:** screenshot, plus a written explanation of the Argo CD reconcile loop (below).

**Status: done.** Argo CD **v3.6.7** runs in namespace `argocd` on the `emp-week2` kind cluster.
The UI and API answer at **http://argocd.localtest.me:8080** through ingress-nginx. The admin
password was rotated, `argocd-initial-admin-secret` was deleted, and the `argocd` CLI v3.6.7 is
logged in as `admin`.

## Evidence

| File | What it proves |
|---|---|
| [`docs/evidence/g2-cluster.txt`](../docs/evidence/g2-cluster.txt) | 7 Argo CD pods Running, the Ingress, the 3 CRDs, initial admin secret deleted |
| [`docs/evidence/g2-cli.txt`](../docs/evidence/g2-cli.txt) | CLI v3.6.7 talks to server v3.6.7; logged in as `admin` |
| [`docs/evidence/g2-verify.txt`](../docs/evidence/g2-verify.txt) | Read-only re-check: UI `HTTP 200` with 0 redirects, `/api/version` = v3.6.7, `server.insecure` set, password changed at `2026-12-23T07:00:04Z` (install was 2026-12-22), CLI session and `argocd cluster list` working |
| [`docs/evidence/g2-ui.png`](../docs/evidence/g2-ui.png) | Screenshot of the logged-in Argo CD UI |

## What runs where

```mermaid
flowchart LR
    b([Browser / argocd CLI]) -->|"http://argocd.localtest.me:8080"| hp["host :8080<br/>(kind extraPortMappings → :80)"]
    hp --> ing["ingress-nginx<br/>(TLS would end here)"]
    ing -->|"plain HTTP :80"| srv["argocd-server<br/>(server.insecure=true)<br/>UI + API + gRPC-web"]
    subgraph argocd["namespace argocd"]
      srv --> redis[("argocd-redis<br/>cache")]
      srv --> repo["argocd-repo-server<br/>clones Git, renders<br/>Helm / Kustomize / YAML"]
      ctrl["argocd-application-controller<br/>(StatefulSet, the reconcile loop)"] --> repo
      appset["argocd-applicationset-controller<br/>(ApplicationSets, G-4)"]
      dex["argocd-dex-server<br/>(SSO, unused)"]
      notif["argocd-notifications-controller"]
    end
    ctrl -->|"watch + apply"| k8s[("Kubernetes API<br/>emp-week2")]
    repo -->|"git fetch"| gh[("GitHub repos")]
```

## How it was installed

Run from the repo root after `source scripts/env.sh` (cluster `emp-week2`, its own kubeconfig;
the `devops-store` cluster is never touched).

```bash
# 1. Install Argo CD v3.6.7 (pinned) with server-side apply
kubectl create namespace argocd
kubectl apply -n argocd --server-side --force-conflicts \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.7/manifests/install.yaml
kubectl -n argocd rollout status deploy/argocd-server
```

**Why `--server-side --force-conflicts`:** a normal (client-side) `kubectl apply` stores the whole
object in the `kubectl.kubernetes.io/last-applied-configuration` annotation. The
`applicationsets.argoproj.io` CRD is so large that this annotation goes over the **256 KB
annotation limit**, and the apply fails with `metadata.annotations: Too long`. Server-side apply
tracks field ownership in `managedFields` instead, so no annotation is written.
`--force-conflicts` takes over fields that an earlier client-side apply already owned.

```bash
# 2. Let argocd-server speak plain HTTP behind the Ingress
kubectl -n argocd patch configmap argocd-cmd-params-cm --type merge \
  -p '{"data":{"server.insecure":"true"}}'
kubectl -n argocd rollout restart deploy/argocd-server

# 3. Expose the UI
kubectl apply -f argocd/argocd-ingress.yaml
```

**Why `server.insecure: "true"`:** by default `argocd-server` serves HTTPS only and redirects
every HTTP request to HTTPS. ingress-nginx talks to it over HTTP, so each request bounces back
as a redirect, and the browser ends up in an **HTTP → HTTPS redirect loop**. There are two fixes:

| Option | How | Trade-off |
|---|---|---|
| **`server.insecure: "true"`** (used) | argocd-server serves plain HTTP; the Ingress terminates TLS (none on local kind) | Simple and standard for ingress-nginx. Traffic between Ingress and pod is unencrypted inside the cluster |
| ssl-passthrough | Ingress forwards raw TLS to argocd-server (`nginx.ingress.kubernetes.io/ssl-passthrough`) | ingress-nginx must run with `--enable-ssl-passthrough`; the Ingress can't inspect or route HTTP |

`server.insecure` is read from `argocd-cmd-params-cm` only at start, hence the `rollout restart`.

[`argocd-ingress.yaml`](argocd-ingress.yaml) explained:

| Line | Meaning |
|---|---|
| `namespace: argocd` | An Ingress can only send traffic to Services in its own namespace |
| `force-ssl-redirect: "false"` | Don't let ingress-nginx redirect HTTP → HTTPS (there's no certificate on local kind) |
| `backend-protocol: "HTTP"` | ingress-nginx → argocd-server is plain HTTP (matches `server.insecure`) |
| `ingressClassName: nginx` | Handled by the ingress-nginx controller installed in K-1 |
| `host: argocd.localtest.me` | `*.localtest.me` resolves to 127.0.0.1 → kind host port 8080 → ingress-nginx |
| `path: /`, `pathType: Prefix` | Everything on that host (UI, `/api`, gRPC-web) goes to argocd-server |
| `service: argocd-server`, `port: 80` | The Service's HTTP port |

```bash
# 4. Install the CLI (same version as the server)
curl -sSL -o /tmp/argocd https://github.com/argoproj/argo-cd/releases/download/v3.6.7/argocd-linux-amd64
sudo install -m 555 /tmp/argocd /usr/local/bin/argocd

# 5. Log in with the generated initial password (printed once, never saved to a file)
argocd admin initial-password -n argocd
argocd login argocd.localtest.me:8080 --grpc-web --plaintext --username admin

# 6. Rotate the admin password, then remove the initial one
argocd account update-password
kubectl -n argocd delete secret argocd-initial-admin-secret
```

**Why `--grpc-web --plaintext`:** the CLI normally speaks raw gRPC over HTTP/2 with TLS.
`--plaintext` matches `server.insecure` (no TLS), and `--grpc-web` wraps gRPC in normal HTTP
requests, which pass through ingress-nginx without special gRPC configuration.

**Why delete `argocd-initial-admin-secret`:** it holds the first, auto-generated password in a
Secret anyone with read access in `argocd` can see. After rotation it's useless and only a risk.
Argo CD itself keeps only a **bcrypt hash** of the new password in `argocd-secret`
(`admin.password`, with the change time in `admin.passwordMtime`). Neither password is stored in Git.

## The Argo CD reconcile loop

Argo CD is a Kubernetes **controller**: it keeps comparing the **desired state** (what Git says)
with the **live state** (what the cluster has) and acts on the difference. It never needs
`kubectl apply` from a person or a CI job.

```mermaid
flowchart LR
    git[("Git repo<br/>desired state")] -->|"1. fetch + render<br/>(helm template / kustomize build)"| repo["argocd-repo-server"]
    repo -->|"2. rendered manifests"| ctrl["argocd-application-controller"]
    k8s[("Kubernetes API<br/>live state")] -->|"3. watch (informers)"| ctrl
    ctrl -->|"4. diff → Synced / OutOfSync<br/>+ Healthy / Progressing / Degraded"| ui["UI / CLI / API"]
    ctrl -->|"5. sync: apply (+ selfHeal, prune)"| k8s
```

1. **Desired state from Git.** `argocd-repo-server` clones the repo of each Application at its
   `targetRevision`, and renders it (plain YAML, Helm chart with values files, or Kustomize) into
   plain Kubernetes manifests. Results are cached in Redis by commit SHA.
2. **Live state from the cluster.** `argocd-application-controller` watches every resource it
   manages through the Kubernetes API (informers), so it always has an up-to-date live view.
3. **Compare (diff).** The controller diffs desired vs live, resource by resource, ignoring fields
   Kubernetes fills in itself. Result per Application:
   - **Sync status:** `Synced` (live = Git) or `OutOfSync` (something differs).
   - **Health status:** `Healthy`, `Progressing`, `Degraded`, `Missing`, ... from built-in health
     checks (e.g. a Deployment is Healthy when its new ReplicaSet is fully available).
4. **When does it compare?**
   - **Every 120 s + up to 60 s jitter** (so about every 2–3 minutes). That's the controller's
     `--app-resync` default in v3.6.7 (`timeout.reconciliation` in `argocd-cm`, not overridden
     here; it was 180 s in Argo CD 2.x). Git is polled at the same interval.
   - **Right away** on a Git **webhook**, a manual **Refresh** (UI / `argocd app get --refresh`),
     or a change to a watched live resource.
5. **Act (sync).**
   - **Manual sync** (default): Argo CD only reports `OutOfSync`; a person clicks Sync /
     runs `argocd app sync`.
   - **Automated sync** (`syncPolicy.automated`, used from G-3): a new Git commit is applied
     automatically.
     - **`selfHeal: true`**: a manual change in the cluster (`kubectl edit`, `kubectl scale`) is
       also seen as drift and **reverted to the Git version**. This is what G-3 has to prove.
     - **`prune: true`**: a resource **removed from Git** is **deleted** from the cluster (without
       it, Argo CD only marks it as extra).
   - A sync runs in phases **PreSync → Sync → PostSync** and in **sync waves**, so for example a DB
     migration hook runs before the app pods (G-7).

So **Git is the single source of truth**: changing the app means committing to Git, and the loop
makes the cluster follow. Rollback is a `git revert`.

## Notes

- **No Applications yet.** `argocd app list` is empty and the in-cluster target shows
  *"Cluster has no applications"*. Applications per environment come in **G-3**
  (`employee-management-gitops` repo).
- `argocd-dex-server` (SSO) and `argocd-notifications-controller` are part of the standard install
  but unused here.
- Argo CD adds about 1 GB of memory to the cluster. Check `free -m` before adding more environments.
