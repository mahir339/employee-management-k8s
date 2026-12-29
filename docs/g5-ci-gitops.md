# G-5: CI to GitOps with GitHub Actions (Variant M)

**Task:** build, test and scan the images, push SHA-tagged images to GHCR, and open a PR in the
GitOps repo that updates the image tag; merging that PR triggers the deployment.
**Done When:** an end-to-end demo from code change to running pod with **zero manual
`kubectl apply`**.

**Status: done.** Run #2
([52448634514](https://github.com/mahir339/employee-management-k8s/actions/runs/52448634514))
tested, built, scanned and pushed both images in **2 min 8 s** and opened GitOps PR #1. In the
live demo a code change went from `git push` to a **running, healthy pod in 5 min 22 s**, with
the PR merge as the only manual step and no `kubectl apply`:
[Demo: code change to running pod](#demo-code-change-to-running-pod).

One workflow, [`.github/workflows/ci-gitops.yml`](../.github/workflows/ci-gitops.yml), runs in the
app repo [`employee-management-k8s`](https://github.com/mahir339/employee-management-k8s). It
**never talks to the cluster**. Its last step opens a PR in
[`employee-management-gitops`](https://github.com/mahir339/employee-management-gitops); after the
merge, Argo CD on the G-4 kind cluster `emp-g4` does the deploying. `employee-mgmt-dev` takes its
values from the GitOps repo `main` and the chart from the app repo `main`.

## The whole path

```mermaid
flowchart LR
    dev([Developer]) -->|"git push main<br/>backend/** or frontend/**"| app["employee-management-k8s"]
    subgraph gha["GitHub Actions: ci-gitops"]
      tb["test-backend<br/>pytest"]
      tf["test-frontend<br/>oxlint, vitest, build"]
      img["image (matrix: backend, frontend)<br/>buildx build, Trivy scan, push"]
      pr["gitops-pr<br/>yq + gh pr create"]
      tb --> img
      tf --> img
      img --> pr
    end
    app --> tb
    app --> tf
    img -->|"GITHUB_TOKEN<br/>packages: write"| ghcr[("GHCR<br/>employee-backend:SHA<br/>employee-frontend:SHA")]
    pr -->|"GITOPS_TOKEN<br/>branch ci/dev-SHORT"| gpr["PR in employee-management-gitops<br/>envs/dev/values.yaml image.tag"]
    gpr -->|"a person merges"| gmain[("GitOps main")]
    gmain -->|"Git poll, about 2-3 min"| argo["Argo CD on emp-g4<br/>employee-mgmt-dev"]
    argo -->|"helm template + apply"| pods["new pods in<br/>employee-mgmt-dev"]
    pods -->|"anonymous pull"| ghcr
```

| Who | Does | With |
|---|---|---|
| Developer | Pushes a code change to `main` of the app repo | Own GitHub account |
| GitHub Actions (app repo) | Tests, builds, scans and pushes both images, opens the GitOps PR | `GITHUB_TOKEN` for GHCR, `GITOPS_TOKEN` for the GitOps repo |
| GHCR | Stores `ghcr.io/mahir339/employee-backend` and `employee-frontend` (public, linked to the app repo) | |
| Reviewer | Reads the PR (images, commit, run link) and merges it | Own GitHub account |
| Argo CD (`emp-g4`) | Sees the new commit on GitOps `main`, renders the chart with the new tag, applies it | Its own read access to both repos |
| kubelet on the kind nodes | Pulls the new images | Nothing: the packages are public, no `imagePullSecret` |

## `ci-gitops.yml`, block by block

### Triggers, concurrency, permissions, env

| Line | Meaning and why |
|---|---|
| `name: ci-gitops` | Name shown in the Actions tab |
| `on.push.branches: [main]` | Only commits on `main` can end up deployed |
| `paths: ["backend/**", "frontend/**", ".github/workflows/ci-gitops.yml"]` | Only a change that alters an image (or the workflow itself) starts a build. A change in `helm/` or `docs/` doesn't: the chart reaches Argo CD straight from `main`, no new image needed |
| `on.pull_request` (same branches and paths) | A PR to `main` runs the tests, the build and the scan, so problems show before the merge. Login, push and the GitOps PR are skipped by their `if:` |
| `workflow_dispatch:` | "Run workflow" button, e.g. to rebuild after a base-image fix. This event has no `head_commit`, so the PR body's commit message is empty |
| `concurrency.group: ci-gitops-${{ github.ref }}` | One group per branch (`refs/heads/main`) or per PR (`refs/pull/<n>/merge`) |
| `cancel-in-progress: true` | A newer push cancels the older run that is still going; the newer commit contains the older one. Tags are per commit, so nothing is overwritten |
| `permissions: contents: read` | Default for every job: `GITHUB_TOKEN` can only read this repo |
| `IMAGE_PREFIX: ghcr.io/mahir339` | GHCR image names must be lowercase |
| `GITOPS_REPO: mahir339/employee-management-gitops` | Where the PR goes |
| `GITOPS_ENV: dev` | CI bumps only dev; stg and prod are promoted by a person |
| `TRIVY_IMAGE: aquasec/trivy:0.77.0` | Exact scanner version: same result locally and in CI, no surprise from a new release |

### Jobs `test-backend` and `test-frontend` (run in parallel, no `needs`)

| Line | Meaning and why |
|---|---|
| `runs-on: ubuntu-latest` | A fresh GitHub-hosted VM per job; nothing left over from earlier runs |
| `defaults.run.working-directory: backend` (`frontend`) | Every `run:` step starts in that folder. It does **not** apply to `uses:` steps, so `cache-dependency-path` still needs the folder prefix |
| `actions/checkout@v7` | Clones the commit that started the run (`github.sha`) |
| `setup-python@v7`, `python-version: "3.12"` | Same Python as the image (`python:3.12-alpine3.22`) |
| `cache: pip`, `cache-dependency-path: backend/requirements*.txt` | Re-uses downloaded packages; the cache key is a hash of both requirements files, so a version change starts a fresh cache |
| `pip install -r requirements.txt -r requirements-dev.txt` | App dependencies (exact pins, the same as the image) + test-only ones (`pytest`, `httpx2`), which never go into the image |
| `pytest -q` | `pytest.ini` sets `pythonpath = .` (so `import main` works) and `testpaths = tests`. One failing test → exit code ≠ 0 → job fails |
| `setup-node@v7`, `node-version: "22"`, `cache: npm` | Same Node as the image (`node:22-alpine3.22`); the npm cache is keyed on `package-lock.json` |
| `npm ci` | Installs exactly what `package-lock.json` says and fails if it doesn't match `package.json` (`npm install` could change the lock) |
| `npm run lint` → `oxlint` | Errors fail the job, warnings don't |
| `npm test` → `vitest run` | One run, no watch mode |
| `npm run build` → `tsc -b && vite build` | Type check, then the production bundle: the same command the frontend Dockerfile runs |

### Job `image` (matrix: backend, frontend)

| Line | Meaning and why |
|---|---|
| `needs: [test-backend, test-frontend]` | No image is built from code whose tests failed |
| `permissions: contents: read`, `packages: write` | Job-level `permissions` **replace** the workflow default (they aren't added to it), so `contents: read` is repeated for checkout. `packages: write` lets `GITHUB_TOKEN` push to GHCR, in this job only |
| `strategy.matrix.include` | Two parallel copies of the job, each with its own `name`, `context`, `dockerfile`. Default `fail-fast: true`: if one copy fails, the other is cancelled |
| `context: backend` | `backend/Dockerfile` copies `requirements.txt`, `main.py`, `migrate.py` from `backend/` |
| `context: .` | `frontend/Dockerfile` copies `frontend/package*.json`, `frontend/` and `frontend/nginx.conf`: paths from the repo root |
| `IMAGE: ghcr.io/mahir339/employee-${{ matrix.name }}:${{ github.sha }}` | The full 40-character commit SHA is the tag: one tag = one commit, never reused |
| `docker/setup-buildx-action@v4` | Creates a BuildKit builder (`docker-container` driver), needed for the `type=gha` cache and the `provenance`/`sbom` switches |

**Build step** (`docker/build-push-action@v7`):

| Input | Meaning and why |
|---|---|
| `context`, `file` | From the matrix |
| `pull: true` | Always pull the newest base image, so a base-image fix is picked up without a code change |
| `build-args: APP_VERSION=${{ github.sha }}` | The backend Dockerfile turns it into `ENV APP_VERSION`; `/api/version` then returns the commit SHA, which proves which build a pod runs. The frontend Dockerfile doesn't declare it, so it's ignored there |
| `labels: org.opencontainers.image.source=…` | GHCR uses this label to link the package to the app repo |
| `labels: org.opencontainers.image.revision=…` | Commit SHA in the image metadata (`docker inspect`) |
| `load: true`, `push: false` | Put the image into the runner's local Docker engine, **not** the registry, so Trivy scans it before anything is pushed |
| `provenance: false`, `sbom: false` | No attestation manifests: the result is one plain image manifest (see [run #1](#run-1-push-denied)) |
| `cache-from` / `cache-to: type=gha,…,scope=${{ matrix.name }}` | Layers go to the GitHub Actions cache, one scope per image so the two don't evict each other. `mode=max` also caches the builder stages (`pip install`, `npm ci`), not only the final layers |

**Scan step:** `docker run --rm -v /var/run/docker.sock:/var/run/docker.sock "$TRIVY_IMAGE" image …`

| Part | Meaning and why |
|---|---|
| `-v /var/run/docker.sock:…` | Trivy runs as a container and reads the image from the local engine through its socket |
| `--scanners vuln` | Only known vulnerabilities (Alpine packages + Python/npm libraries). Secrets are Gitleaks' job, before every push |
| `--severity HIGH,CRITICAL` | Ignore LOW/MEDIUM |
| `--ignore-unfixed` | Only findings that **have** a fixed version, i.e. something we can act on. An unfixed CVE would block every build with nothing to do about it |
| `--exit-code 1` | Any remaining finding → exit 1 → step and job fail → nothing pushed, no PR |
| `--no-progress` | No progress bar in the log |

**Login and push:**

| Line | Meaning and why |
|---|---|
| `if: github.event_name != 'pull_request'` | PR runs never log in or push |
| `docker/login-action@v4`: `registry: ghcr.io`, `username: ${{ github.actor }}`, `password: ${{ secrets.GITHUB_TOKEN }}` | `GITHUB_TOKEN` is created by GitHub for this run and expires when the job ends; no registry secret to store or rotate |
| Push: the same inputs as Build, plus `push: true` | Every layer is a cache hit, so this step only uploads (near-instant), and the pushed layers are the ones Trivy scanned |
| `cache-from` only | The build step already wrote the cache |

### Job `gitops-pr`

| Line | Meaning and why |
|---|---|
| `needs: image` | Waits for **both** matrix copies: a PR never names an image that wasn't pushed |
| `if: github.event_name != 'pull_request' && github.ref == 'refs/heads/main'` | Only for `main` (a push, or a manual run on `main`) |
| no `permissions:` | Inherits `contents: read`; this job writes nothing with `GITHUB_TOKEN` |
| checkout with `repository: ${{ env.GITOPS_REPO }}`, `token: ${{ secrets.GITOPS_TOKEN }}`, `path: gitops` | Clones the **other** repo into `./gitops`. checkout stores the token in the clone's git config, so the later `git push` uses it |
| `f="envs/$GITOPS_ENV/values.yaml"`, `export TAG="$GITHUB_SHA"` | The file to edit; `TAG` is exported because `yq` reads it with `strenv()` |
| `yq -i '.image.tag = strenv(TAG) \| .image.backend = … \| .image.frontend = …'` | Edits the file in place (`yq` v4 is preinstalled on `ubuntu-latest`). `strenv` always gives a string, so a SHA of only digits (or like `1e5…`) isn't written as a number. Setting `backend`/`frontend` made the first PR switch dev to GHCR; later it changes nothing |
| `git diff -- "$f"` | Shows the change in the job log |
| `GH_TOKEN: ${{ secrets.GITOPS_TOKEN }}` | The `gh` CLI reads its token from `GH_TOKEN` |
| `COMMIT_MSG: ${{ github.event.head_commit.message }}` | The developer's commit message, as an environment variable, never pasted into the script (see [Security](#security-choices)) |
| `RUN_URL`, `COMMIT_URL` | Links for the PR body |
| `if git diff --quiet; then … exit 0; fi` | Nothing changed (e.g. a re-run of the same commit): stop without error |
| `short="${GITHUB_SHA::7}"`, `branch="ci/${GITOPS_ENV}-${short}"` | Bash substring (first 7 characters); branch e.g. `ci/dev-9be9b47` |
| `git config user.name "github-actions[bot]"`, `user.email "41898282+…"` | Commit author shown as the Actions bot (41898282 is its GitHub user id) |
| `git switch -c "$branch"`, `git commit -qam "chore(dev): deploy <short> (image.tag <sha>)"` | New branch from the GitOps `main`; `-a` stages the changed file, `-q` is quiet |
| `git push -q --force origin "$branch"` | `--force` only affects this CI branch: a re-run overwrites it instead of failing. `main` is never pushed to |
| `gh pr list --head "$branch" …` not empty → `exit 0` | A PR for this branch is already open: don't open a second one |
| `{ echo …; printf '%s\n' "$COMMIT_MSG"; … } > /tmp/body.md` | PR body: commit link, both image references, the commit message, what merging does, run link |
| `gh pr create --repo … --base main --head "$branch" --title "deploy(dev): employee-mgmt <short>" --body-file /tmp/body.md` | Opens the PR, under the account that owns `GITOPS_TOKEN` |

**After the merge** (no CI involved): Argo CD notices the new GitOps commit and renders the chart
with the new tag. The `image:` of the backend and frontend Deployments changes, so each gets a new
ReplicaSet and a rolling update. The migration Job gets a new name, so Argo CD creates
`db-migrate-<sha>` and prunes the old one ([below](#migration-job-chart-020)).

## Tests

### Backend: 16 pytest tests ([`backend/tests/test_api.py`](../backend/tests/test_api.py))

The real FastAPI routes, Pydantic models and cache logic run; only MySQL and Redis are fakes. The
fixture `rows` uses `monkeypatch` to replace `main.db` (yields a `FakeConn` over a fresh copy of 3
seed rows) and `main.cache` (a `FakeRedis`).
- `FakeCursor` collapses whitespace, upper-cases the SQL and understands exactly the statements in
  `main.py` (`SELECT 1`, select by id, list, `INSERT`, `UPDATE`, `DELETE`). Anything else raises
  `AssertionError`, so new SQL in `main.py` fails the tests until the fake learns it.
- `FakeRedis` has `get`, `setex`, `delete`, `ping`; with `down=True` each raises `redis.ConnectionError`.
- `TestClient` (Starlette) calls the app in-process; it needs `httpx2`, because Starlette's
  `TestClient` deprecates plain `httpx`.

| Test | Proves |
|---|---|
| `test_health_is_ok_without_dependencies` | Liveness `/health` → 200 `{"status": "ok"}` without MySQL or Redis |
| `test_version_reports_the_build_version` | `/api/version` returns `APP_VERSION` (the SHA CI bakes in) and the pod name |
| `test_list_is_newest_first_and_cached` | List is newest first (ids 3, 2, 1); 1st call `X-Cache: MISS`, 2nd `HIT` with the same body; `X-Served-By` set |
| `test_list_filters` (parametrized ×6) | Department is case-insensitive; `All` = no filter; search matches name, role, email; a combined filter can return nothing |
| `test_create_returns_201_and_invalidates_cache` | POST → 201 with id 4; the next list is a `MISS` and shows the new row first |
| `test_create_rejects_missing_fields` | Missing fields → 422 (Pydantic validation) |
| `test_update_changes_row_and_404_for_unknown_id` | PUT changes the row; unknown id → 404 |
| `test_delete_then_404` | DELETE → 204 and the row is gone; a second DELETE → 404 |
| `test_list_still_works_when_redis_is_down` | The cache is best-effort: Redis errors are swallowed and data comes from MySQL |
| `test_ready_is_200_when_mysql_and_redis_answer` | Readiness → 200, both checks `ok` |
| `test_ready_is_503_when_dependencies_are_down` | MySQL `OperationalError` + Redis down → 503 `not-ready`, both checks start with `fail` |

Not covered: real SQL against a real MySQL. That is exercised in dev by the migration Job and the
readiness probe.

### Frontend: 7 vitest tests

| File | Tests | Proves |
|---|---|---|
| [`src/api/employees.test.ts`](../frontend/src/api/employees.test.ts) | 5 | `fetch` replaced with `vi.stubGlobal` (no backend): list uses the relative `/api/employees`; a 503 throws `Failed to load employees`; create is POST with JSON header and body; update is PUT on `/api/employees/7`; delete is DELETE and a 404 throws |
| [`src/components/StatsStrip.test.tsx`](../frontend/src/components/StatsStrip.test.tsx) | 2 | Rendered to an HTML string with `react-dom/server` `renderToStaticMarkup` (no DOM library): 3 members, `67% of workforce` active, 2 departments; an empty list shows `0%` (no division by zero) |

`tsconfig.app.json` excludes `src/**/*.test.ts` and `src/**/*.test.tsx`, so the production type
check (`tsc -b`) and build ignore the test files; vitest compiles them on its own.

### Run them locally (no Python or Node on the host)

From the repo root (`~/k8s-week2-employee-mgmt/employee-management`):

```bash
# backend: 16 tests
docker run --rm -v "$PWD/backend:/src:ro" python:3.12-slim sh -c 'cp -r /src /tmp/b && cd /tmp/b && pip install -q -r requirements.txt -r requirements-dev.txt && python -m pytest -q'
# frontend: lint, 7 tests, type check + build
docker run --rm -v "$PWD/frontend:/app" -w /app node:22-alpine3.22 sh -c 'npm ci && npm run lint && npm test && npm run build'
```

- Backend: the folder is mounted read-only (`:ro`) and copied to `/tmp`, so no `__pycache__` or
  `.pytest_cache` lands in your working copy.
- Frontend: the mount is read-write; `npm ci` replaces `frontend/node_modules` and the build writes
  `frontend/dist` (both git-ignored). They are written by the container's root user; if a host
  `npm` complains later, `sudo chown -R "$USER" frontend/node_modules frontend/dist`.

**Preflight before the first push:** `actionlint` on the workflow (clean), and both images built
and scanned locally with the same Trivy flags.

## Security choices

| Choice | Why |
|---|---|
| Workflow default `permissions: contents: read`; `packages: write` only in `image` | Least privilege: a test step can't push images or change the repo |
| Two tokens | `GITHUB_TOKEN` only works on the repo the workflow runs in, so it can't push a branch or open a PR in the GitOps repo; that needs `GITOPS_TOKEN`. GHCR uses `GITHUB_TOKEN`: short-lived, nothing to rotate |
| `GITOPS_TOKEN` is a fine-grained token: only `employee-management-gitops`, Contents read/write + Pull requests read/write | If it leaks, it can't touch the app repo, GHCR or any other repo |
| Stored as an Actions secret in the app repo | Masked in logs, never in Git |
| `COMMIT_MSG` passed via `env:` | `${{ … }}` inside `run:` is pasted into the script text **before** bash runs it, so a commit message like `"; curl … \| sh; "` would run. As an env variable bash only ever treats it as data (`printf '%s\n' "$COMMIT_MSG"`) |
| Actions pinned by major (`checkout@v7`, `setup-python@v7`, `setup-node@v7`, `setup-buildx-action@v4`, `build-push-action@v7`, `login-action@v4`); Trivy exact (`0.77.0`) | Fixes arrive, breaking changes don't. Pinning actions to a commit SHA would be stricter (a tag can be moved); not done here |
| Trivy gate before push | Fixable HIGH/CRITICAL findings never reach GHCR or a cluster |
| PR, not a direct commit to GitOps `main` | A person approves each deployment; the GitOps history is the deployment log |
| Gitleaks before every push | A token pasted by mistake is caught before it reaches GitHub |
| No secrets in Git or in the images | DB passwords are the Secret `db-credentials` (created at bootstrap); config comes from ConfigMap/Secret at runtime. So the GHCR packages can be public and the nodes need no `imagePullSecret` (anonymous manifest pull returned HTTP 200) |

## Migration Job (chart 0.2.0)

In [`migrate-job.yaml`](../helm/employee-mgmt/templates/migrate-job.yaml) the Job is now named
after the image tag:

```yaml
name: {{ printf "db-migrate-%s" (regexReplaceAll "[^a-z0-9-]+" (.Values.image.tag | toString | lower) "-") | trunc 63 | trimSuffix "-" }}
```

| Piece | Meaning |
|---|---|
| `.Values.image.tag \| toString \| lower` | The tag as a lowercase string |
| `regexReplaceAll "[^a-z0-9-]+" … "-"` | Every run of characters outside `a-z 0-9 -` becomes one `-` (`1.0.0` → `1-0-0`) |
| `printf "db-migrate-%s"` | `db-migrate-1-0-0`, or `db-migrate-<40-char sha>` (51 characters) |
| `trunc 63` | Kubernetes copies the Job name into a label on its pods, and label values are at most 63 characters |
| `trimSuffix "-"` | A name may not end with `-` (possible after `trunc`) |

**Why:** a Job's pod template is **immutable**. With one fixed name (`db-migrate`), a new image tag
means changing that template, and the Argo CD sync fails with `field is immutable`. With the tag in
the name, a new tag is a **new** Job: Argo CD creates it, and `prune: true` deletes the old one.
Verified: after the chart change Argo CD replaced `db-migrate` with `db-migrate-1-0-0`
automatically. The chart version went to `0.2.0` because a template changed; the bump itself only
changes the `helm.sh/chart` label in object metadata (not on pod templates), so it restarts nothing.

Limit: a plain Job runs **alongside** the new backend pods, not strictly before them. G-7 turns it
into an Argo CD **PreSync** hook.

## What went wrong and how it was fixed

### Trivy found 4 HIGH findings in `cryptography 44.0.0`

Found in the local preflight, before the first push:

| Finding | Fixed in |
|---|---|
| CVE-2026-26007 | 46.0.5 |
| CVE-2026-69247 | 50.0.0 |
| CVE-2026-69249 | 49.0.0 |
| GHSA-537c-gmf6-5ccf, "Vulnerable OpenSSL included in cryptography wheels" | 48.0.1 |

Fix: `cryptography 51.0.1` (with `cffi 2.1.1`, `pycparser 3.12`) in `requirements.txt`. Both images
then scanned with **0** fixable HIGH/CRITICAL. The last finding is about the OpenSSL **inside the
wheel**, so `apk upgrade` in the Dockerfile can't fix it; only a newer wheel does.
`cryptography` stays because PyMySQL needs it to log in with MySQL 8's default
`caching_sha2_password` method.

### Run #1: push denied

Run #1 (commit `97e04c1`): tests, builds, scans and the GHCR login passed. The Push step uploaded
every layer, then failed with `error from registry: denied` on the tagged manifest; the package
only got an untagged digest. That first version used plain `docker build` + `docker push`. Most
likely the runner's Docker engine pushed an **image index with attestation manifests** and GHCR
refused that tagged index; the fix below made it work, but the cause was not proven.

Fix (commit `9be9b47`): build with `docker/build-push-action` (buildx) and `provenance: false`,
`sbom: false`, so **one plain OCI image manifest** is pushed. Layers come from the `type=gha` cache,
so the push step is near-instant. Run #2 succeeded in 2 min 8 s and opened GitOps PR #1.

### Notes

- The first GitOps PR also switched dev from the local kind images (`employee-backend:1.0.0`) to
  GHCR. `yq` rewrote some formatting in `envs/dev/values.yaml` (removed blank lines, the spacing
  before one comment): cosmetic and one-time; later PRs change only the `tag:` line.
- `oxlint` reports 2 warnings (`react` set-state-in-effect in `src/App.tsx` and
  `src/components/EmployeeDrawer.tsx`) that existed before G-5. 0 errors; warnings don't fail the job.

## Demo: code change to running pod

The change: `/api/version` also returns `"service": "employee-directory-api"`, and its test checks
that (commit `4049e7d`). Full log with the diffs and every timestamp:
[`g5-demo.txt`](https://github.com/mahir339/employee-management-gitops/blob/main/docs/evidence/g5-demo.txt)
in the GitOps repo.

| Time (UTC, 2026-12-29) | Since push | What happened | Who |
|---|---|---|---|
| 04:38:17 | 0 | `git push` of `4049e7d` to `main` (tests passed locally first, Gitleaks clean) | developer |
| 04:42:47 | +4 min 30 s | Run done: 16 + 7 tests, both images built, Trivy clean, `ghcr.io/mahir339/employee-{backend,frontend}:4049e7d…` pushed | GitHub Actions |
| 04:42:49 | +4 min 32 s | Branch `ci/dev-4049e7d` pushed and **PR #2** opened in the GitOps repo; diff = the `tag` line only | GitHub Actions |
| 04:42:50 | +4 min 33 s | PR #2 merged (fast-forward of the GitOps `main`) | developer |
| 04:43:15 | +4 min 58 s | Argo CD synced `employee-mgmt-dev` to GitOps commit `1cb69b2` | Argo CD |
| 04:43:39 | **+5 min 22 s** | Synced + Healthy: new backend + frontend pods on the GHCR images, Job `db-migrate-4049e7d…` Complete | Argo CD / Kubernetes |

The running pod answers with the new field and the commit SHA as its version:

```
$ curl -s http://api.emp.dev.localtest.me:8080/api/version
{"service":"employee-directory-api","version":"4049e7d064b10629205b0c37625fce92d7a8c667","pod":"backend-64d46d45df-gvjkx"}
```

`kubectl` was only used to **read** state for the evidence. Most of the 5 minutes is CI (tests,
two image builds, two Trivy scans, pushes); Argo CD's poll happened to come 25 s after the merge,
it can take up to about 3 minutes. Earlier, PR #1 (merged 04:33:45Z) switched dev from the local
`1.0.0` images to GHCR and Argo CD synced it 2 min 58 s after the merge (`g5-before.txt`,
`g5-after-pr1.txt` in the GitOps repo).

## Viva quick answers

| Question | Answer |
|---|---|
| Why SHA tags and not `latest`? | `latest` moves without Git changing, so Argo CD sees no diff and nothing rolls (and `IfNotPresent` keeps the old cached image). A SHA names exactly one commit: you can see what runs (`/api/version`) and go back to it |
| Why a PR instead of CI committing to GitOps `main`? | A person approves every deployment, and CI alone can't deploy. The merged PRs are the deployment history |
| Why two repos? | App repo = how to build (code, Dockerfiles, chart); GitOps repo = what runs where. Different access, and a rollback doesn't touch app code |
| How do you roll back? | `git revert` the merge commit in the GitOps repo. Argo CD syncs the old tag; the old image is still in GHCR, so nothing is rebuilt |
| What if a test fails? | That job fails, `image` and `gitops-pr` are skipped (`needs`). Nothing is built, pushed or deployed; dev keeps the last good tag |
| What if Trivy finds something? | `--exit-code 1` fails the matrix job before the push; no image, no PR |
| Why `--ignore-unfixed`? | Only findings with a fixed version fail the build, so every failure has an action (upgrade). An unfixed CVE would block all builds with nothing to do |
| Why can't `GITHUB_TOKEN` open the PR in the GitOps repo? | It is scoped to the repo running the workflow; `permissions:` can narrow it but never extend it to another repo. Hence the fine-grained `GITOPS_TOKEN` |
| Why build twice (Build, then Push)? | To scan **before** pushing. The second run is all cache hits, so it only uploads |
| How long from merge to new pods? | Argo CD polls Git every 120 s + up to 60 s jitter: about 2–3 minutes, then the rolling update. Immediately with a webhook or a manual Refresh |
| Where is the `kubectl apply`? | Nowhere. CI writes only to GHCR and Git; only Argo CD writes to the cluster |
| Why is the migration Job named after the tag? | A Job's pod template is immutable; a new name makes it a new Job, and prune removes the old one |
