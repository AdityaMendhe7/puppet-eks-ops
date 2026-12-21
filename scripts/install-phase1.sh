#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
bash "$root/scripts/check-cluster.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
terraform -chdir="$root/infra" output -json phase1_config > "$tmp/config.json"
python3 "$root/scripts/render-phase1.py" "$tmp/config.json" "$tmp"

version="$(kubectl version -o json | python3 -c 'import json,sys; v=json.load(sys.stdin)["serverVersion"]; print(v["major"]+"."+v["minor"].rstrip("+"))')"
tag="${CA_IMAGE_TAG:-v1.35.0}"
if [[ "$tag" != "v$version."* ]]; then
  echo "Set CA_IMAGE_TAG to a published Cluster Autoscaler image matching Kubernetes $version." >&2
  exit 1
fi

helm upgrade --install metrics-server metrics-server \
  --repo https://kubernetes-sigs.github.io/metrics-server/ --version 3.14.0 \
  -n kube-system --wait --timeout 10m
helm upgrade --install cluster-autoscaler cluster-autoscaler \
  --repo https://kubernetes.github.io/autoscaler --version 9.59.0 \
  -n kube-system -f "$tmp/autoscaler.json" --set-string "image.tag=$tag" --wait --timeout 10m
helm upgrade --install aws-load-balancer-controller aws-load-balancer-controller \
  --repo https://aws.github.io/eks-charts --version 3.8.0 \
  -n kube-system -f "$tmp/lbc.json" --wait --timeout 10m

kubectl apply -f "$root/k8s/namespace.yaml"
kubectl apply -f "$root/k8s/hpa.yaml"
if python3 -c 'import json,sys; sys.exit(not json.load(open(sys.argv[1]))["enable_alb"])' "$tmp/config.json"; then
  kubectl apply -f "$tmp/ingress.json"
fi
if python3 -c 'import json,sys; sys.exit(not json.load(open(sys.argv[1]))["enable_nlb"])' "$tmp/config.json"; then
  kubectl apply -f "$root/k8s/nlb-service.yaml"
fi
