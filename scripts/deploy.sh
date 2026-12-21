#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 || ! $1 =~ ^[0-9]+\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com/[a-z0-9_-]+:[a-f0-9]{40}$ ]]; then
  echo 'Usage: bash scripts/deploy.sh ACCOUNT.dkr.ecr.REGION.amazonaws.com/REPO:FULL_GIT_SHA' >&2
  exit 1
fi
root="$(cd "$(dirname "$0")/.." && pwd)"
kubectl apply -f "$root/k8s/namespace.yaml"
sed "s|IMAGE_PLACEHOLDER|$1|g" "$root/k8s/workload.yaml" | kubectl apply -f -
kubectl -n release-ops rollout status deployment/release-api --timeout=180s
