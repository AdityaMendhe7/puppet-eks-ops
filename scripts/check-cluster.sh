#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cluster="$(terraform -chdir="$root/infra" output -raw cluster_name)"
region="$(terraform -chdir="$root/infra" output -raw region)"
expected="$(aws eks describe-cluster --name "$cluster" --region "$region" --query cluster.endpoint --output text)"
actual="$(kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}')"
if [[ "$actual" != "$expected" ]]; then
  echo "Current kubectl context does not point to the Terraform EKS cluster." >&2
  exit 1
fi
