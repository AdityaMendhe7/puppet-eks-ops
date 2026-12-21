#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
bash "$root/scripts/check-cluster.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
umask 077
terraform -chdir="$root/infra" output -json observability_config > "$tmp/config.json"
python3 "$root/scripts/render-phase2.py" "$tmp/config.json" "$root/observability/config.alloy" "$tmp/config.alloy" "$root/observability/storageclass.yaml" "$tmp/storageclass.yaml"
storage="$(python3 -c 'import json,sys; print(str(json.load(open(sys.argv[1]))["storage"]).lower())' "$tmp/config.json")"

kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
if ! kubectl -n monitoring get secret grafana-admin >/dev/null 2>&1; then
  printf %s "$(openssl rand -base64 32)" > "$tmp/password"
  kubectl -n monitoring create secret generic grafana-admin --from-literal=admin-user=admin --from-file=admin-password="$tmp/password"
fi
kubectl -n monitoring create configmap release-ops-dashboard --from-file="$root/observability/dashboards/release-ops.json" --dry-run=client -o yaml | kubectl label --local -f - grafana_dashboard=1 -o yaml | kubectl apply -f -
if [[ "$storage" == true ]]; then
  kubectl apply -f "$tmp/storageclass.yaml"
fi
helm upgrade --install prometheus prometheus --repo https://prometheus-community.github.io/helm-charts --version 31.3.1 -n monitoring -f "$root/observability/prometheus-values.yaml" --set "server.persistentVolume.enabled=$storage" --wait --timeout 10m
helm upgrade --install tempo tempo --repo https://grafana.github.io/helm-charts --version 1.24.4 -n monitoring -f "$root/observability/tempo-values.yaml" --wait --timeout 10m
helm upgrade --install alloy alloy --repo https://grafana.github.io/helm-charts --version 1.17.0 -n monitoring -f "$root/observability/alloy-values.yaml" --set-file "alloy.configMap.content=$tmp/config.alloy" --wait --timeout 10m
helm upgrade --install grafana grafana --repo https://grafana.github.io/helm-charts --version 10.5.15 -n monitoring -f "$root/observability/grafana-values.yaml" --wait --timeout 10m
