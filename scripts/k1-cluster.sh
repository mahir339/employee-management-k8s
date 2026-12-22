#!/usr/bin/env bash
# K-1: create the kind cluster + ingress-nginx + metrics-server
set -euo pipefail
source "$(dirname "$0")/env.sh"
mkdir -p "$ROOT/.kube"

if ! kind get clusters | grep -qx "$CLUSTER"; then
  kind create cluster --config "$ROOT/k8s/kind/kind-config.yaml" --kubeconfig "$KUBECONFIG" --wait 120s
fi

# ingress-nginx (kind provider manifest, pinned)
kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.12.1/deploy/static/provider/kind/deploy.yaml
kubectl -n ingress-nginx rollout status deploy/ingress-nginx-controller --timeout=300s

# metrics-server (pinned) + kind needs --kubelet-insecure-tls (self-signed kubelet certs)
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/download/v0.7.2/components.yaml
kubectl -n kube-system patch deploy metrics-server --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' || true
kubectl -n kube-system rollout status deploy/metrics-server --timeout=300s

kubectl get nodes -o wide
