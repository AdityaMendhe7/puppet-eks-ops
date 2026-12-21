"""Render chart values and ingress from Terraform outputs."""
import json
import pathlib
import sys

config = json.loads(pathlib.Path(sys.argv[1]).read_text())
directory = pathlib.Path(sys.argv[2])


def write(name, value):
    (directory / name).write_text(json.dumps(value, indent=2) + "\n")


resources = {
    "requests": {"cpu": "100m", "memory": "128Mi"},
    "limits": {"cpu": "500m", "memory": "512Mi"},
}
write("autoscaler.json", {
    "autoDiscovery": {"clusterName": config["cluster"]},
    "cloudProvider": "aws",
    "awsRegion": config["region"],
    "rbac": {"serviceAccount": {
        "create": True, "name": "cluster-autoscaler",
        "annotations": {"eks.amazonaws.com/role-arn": config["autoscaler_role"]},
    }},
    "resources": resources,
})
write("lbc.json", {
    "clusterName": config["cluster"], "region": config["region"], "vpcId": config["vpc"],
    "serviceAccount": {
        "create": True, "name": "aws-load-balancer-controller",
        "annotations": {"eks.amazonaws.com/role-arn": config["lbc_role"]},
    },
    "defaultTags": config["tags"],
    "resources": resources,
})

annotations = {
    "alb.ingress.kubernetes.io/scheme": "internet-facing",
    "alb.ingress.kubernetes.io/target-type": "ip",
    "alb.ingress.kubernetes.io/healthcheck-path": "/healthz",
    "alb.ingress.kubernetes.io/inbound-cidrs": ",".join(config["admin_cidrs"]),
}
if config["alb_certificate_arn"]:
    annotations.update({
        "alb.ingress.kubernetes.io/certificate-arn": config["alb_certificate_arn"],
        "alb.ingress.kubernetes.io/listen-ports": '[{"HTTP":80},{"HTTPS":443}]',
        "alb.ingress.kubernetes.io/ssl-redirect": "443",
    })
else:
    annotations["alb.ingress.kubernetes.io/listen-ports"] = '[{"HTTP":80}]'
rule = {"http": {"paths": [{
    "path": "/", "pathType": "Prefix",
    "backend": {"service": {"name": "release-api", "port": {"number": 80}}},
}]}}
if config["alb_domain"]:
    rule["host"] = config["alb_domain"]
write("ingress.json", {
    "apiVersion": "networking.k8s.io/v1", "kind": "Ingress",
    "metadata": {"name": "release-api", "namespace": "release-ops", "annotations": annotations},
    "spec": {"ingressClassName": "alb", "rules": [rule]},
})
