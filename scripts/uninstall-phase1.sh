#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
bash "$root/scripts/check-cluster.sh"
# Wait for AWS load balancer finalizers before removing their controller.
kubectl -n release-ops delete ingress release-api --ignore-not-found --wait=true --timeout=10m
kubectl -n release-ops delete service release-api-tcp --ignore-not-found --wait=true --timeout=10m
kubectl -n release-ops delete hpa release-api --ignore-not-found
if kubectl -n release-ops get deployment release-api >/dev/null 2>&1; then
  kubectl -n release-ops scale deployment release-api --replicas=2
fi
for release in aws-load-balancer-controller cluster-autoscaler metrics-server; do
  if helm status "$release" -n kube-system >/dev/null 2>&1; then
    helm uninstall "$release" -n kube-system --wait --timeout 10m
  fi
done
