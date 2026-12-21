#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# -gt 1 || ( $# -eq 1 && $1 != --delete-data ) ]]; then
  echo "Usage: bash scripts/uninstall-phase2.sh [--delete-data]" >&2
  exit 1
fi
bash "$root/scripts/check-cluster.sh"
if [[ -n "$(kubectl -n monitoring get pvc -l app.kubernetes.io/instance=prometheus -o name 2>/dev/null || true)" && ${1:-} != --delete-data ]]; then
  echo "Prometheus PVC exists. Back it up or rerun with --delete-data to delete it." >&2
  exit 1
fi
for release in grafana alloy tempo prometheus; do
  if helm -n monitoring status "$release" >/dev/null 2>&1; then
    helm -n monitoring uninstall "$release"
  fi
done
if [[ ${1:-} == --delete-data ]]; then
  kubectl -n monitoring delete pvc -l app.kubernetes.io/instance=prometheus --ignore-not-found
fi
kubectl -n monitoring delete configmap release-ops-dashboard --ignore-not-found
kubectl -n monitoring delete secret grafana-admin --ignore-not-found
echo "Monitoring namespace and storage class were left in place."
