"""G-1: compare the chart's default render with the Week 2 YAML in k8s/base, object by object.

Run from the repo root:
  helm template employee-mgmt helm/employee-mgmt -n employee-mgmt | python3 helm/compare-with-k8s.py .

Prints SAME or DIFF for every object. It ignores only what the chart adds on purpose
(the part-of / managed-by / helm.sh/chart labels, the checksum/config annotation, the
keep / Delete=false annotations on the backup PVC) and the Week 2 demo annotation
kubernetes.io/change-cause. Text blocks are compared trimmed.
"""
import glob
import os
import sys

import yaml

ORIGINALS = ["k8s/base/[1-6]*.yaml"]   # 00-namespace.yaml: the namespace comes from `helm -n`
ADDED_LABELS = {"app.kubernetes.io/part-of", "app.kubernetes.io/managed-by", "helm.sh/chart"}
IGNORED_ANNOTATIONS = {
    "checksum/config",                    # added: rolls pods on config change
    "helm.sh/resource-policy",            # added: keep the backup PVC on uninstall
    "argocd.argoproj.io/sync-options",    # added: Argo CD must not prune the backup PVC
    "kubernetes.io/change-cause",         # Week 2 rollout demo only
}


def load(stream):
    return {(d["kind"], d["metadata"]["name"]): d for d in yaml.safe_load_all(stream) if d}


def clean(obj):
    if isinstance(obj, dict):
        out = {}
        for key, value in obj.items():
            if key == "labels" and isinstance(value, dict):
                value = {k: v for k, v in value.items() if k not in ADDED_LABELS}
                if not value:
                    continue
            if key == "annotations" and isinstance(value, dict):
                value = {k: v for k, v in value.items() if k not in IGNORED_ANNOTATIONS}
                if not value:
                    continue
            out[key] = clean(value)
        return out
    if isinstance(obj, list):
        return [clean(item) for item in obj]
    if isinstance(obj, str):
        return obj.strip()
    return obj


def diff(a, b, path=""):
    if isinstance(a, dict) and isinstance(b, dict):
        for key in sorted(set(a) | set(b), key=str):
            if key not in a:
                yield f"{path}.{key}: only in chart -> {b[key]!r}"
            elif key not in b:
                yield f"{path}.{key}: missing in chart (k8s has {a[key]!r})"
            else:
                yield from diff(a[key], b[key], f"{path}.{key}")
    elif isinstance(a, list) and isinstance(b, list) and len(a) == len(b):
        for i, (x, y) in enumerate(zip(a, b)):
            yield from diff(x, y, f"{path}[{i}]")
    elif a != b:
        yield f"{path}: k8s={a!r} chart={b!r}"


def main():
    repo = sys.argv[1] if len(sys.argv) > 1 else "."
    original = {}
    for pattern in ORIGINALS:
        for path in sorted(glob.glob(os.path.join(repo, pattern))):
            with open(path) as fh:
                original.update(load(fh))
    chart = load(sys.stdin)

    print(f"objects: k8s={len(original)} chart={len(chart)}")
    same = 0
    for key in sorted(set(original) | set(chart)):
        if key not in chart:
            print(f"MISSING in chart: {key[0]}/{key[1]}")
        elif key not in original:
            print(f"EXTRA in chart:   {key[0]}/{key[1]}")
        else:
            problems = list(diff(clean(original[key]), clean(chart[key])))
            same += not problems
            print(f"{'SAME' if not problems else 'DIFF'}  {key[0]}/{key[1]}")
            for problem in problems:
                print(f"      {problem}")
    print(f"summary: {same} of {len(original)} identical")


if __name__ == "__main__":
    main()
