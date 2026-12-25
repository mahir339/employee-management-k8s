# Source this first:  source scripts/env.sh
# Uses a SEPARATE kubeconfig so the default ~/.kube/config (and the
# devops-store cluster) is never touched or switched.
export ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export CLUSTER="${CLUSTER:-emp-week2}"   # G-4 cluster: CLUSTER=emp-g4 source scripts/env.sh
export KUBECONFIG="$ROOT/.kube/$CLUSTER.kubeconfig"
export NS="${NS:-employee-mgmt}"   # override per environment: NS=employee-mgmt-dev ...
alias k=kubectl
