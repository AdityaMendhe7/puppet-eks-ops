#!/usr/bin/env python3
"""Render the Alloy host target from Terraform's observability output."""
import ipaddress
import json
import pathlib
import re
import sys

config = json.loads(pathlib.Path(sys.argv[1]).read_text())
source = pathlib.Path(sys.argv[2]).read_text()
if config["host_metrics"]:
    address = ipaddress.ip_address(config["ops_ip"])
    if address.version != 4 or not address.is_private:
        raise ValueError("Expected a private IPv4 address for the operations host")
    source = source.replace("__OPS_IP__", str(address))
else:
    source = re.sub(r"// BEGIN_HOST_METRICS.*?// END_HOST_METRICS\n", "", source, flags=re.S)
pathlib.Path(sys.argv[3]).write_text(source)
if len(sys.argv) == 6:
    storage = pathlib.Path(sys.argv[4]).read_text()
    tags = "".join(f"  tagSpecification_{i}: {json.dumps(key + '=' + value)}\n"
                   for i, (key, value) in enumerate(config["tags"].items(), 1))
    storage = storage.replace("reclaimPolicy:", tags + "reclaimPolicy:")
    pathlib.Path(sys.argv[5]).write_text(storage)
