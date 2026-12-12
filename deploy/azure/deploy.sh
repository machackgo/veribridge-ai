#!/usr/bin/env bash
# Deploy (or update) the VeriBridge API on Azure Container Apps, idempotently.
#
# Cost controls: Workload-profiles environment using only the serverless Consumption profile
# (custom domains are not available in Express environments), min replicas 0 (scale to zero),
# max replicas 1, no Log Analytics workspace. Nothing here creates always-on compute.
#
# Secrets: read from a local env file (KEY=VALUE lines, never committed) and handed to Azure
# only through a temporary 600-mode file that is deleted on exit. Every variable becomes a
# Container Apps secret referenced by name; nothing secret is printed.
#
# Usage:
#   az login
#   ENV_FILE=/path/to/api.env IMAGE=ghcr.io/<owner>/veribridge-api:amd64-<sha> deploy/azure/deploy.sh
# Full runbook: docs/deployment/AZURE_CONTAINER_APPS.md
set -euo pipefail
: "${ENV_FILE:?set ENV_FILE to the API env file (see apps/api/.env.example)}"
: "${IMAGE:?set IMAGE to an amd64 image reference}"
RG=${RG:-veribridge-rg}
LOC=${LOC:-canadacentral}
ENVNAME=${ENVNAME:-veribridge-env2}
APP=${APP:-veribridge-api}
CPU=${CPU:-1.0}; MEM=${MEM:-2Gi}
MIN_REPLICAS=${MIN_REPLICAS:-0}
HERE=$(cd "$(dirname "$0")" && pwd)
log(){ echo "$(date -u +%FT%TZ) [azure] $*"; }

az account show -o none || { log "not logged in: run az login"; exit 2; }
az extension add --name containerapp --upgrade -y --only-show-errors >/dev/null
az provider register --namespace Microsoft.App --wait --only-show-errors >/dev/null

az group create -n "$RG" -l "$LOC" --only-show-errors -o none
if ! az containerapp env show -g "$RG" -n "$ENVNAME" -o none 2>/dev/null; then
  log "creating environment $ENVNAME in $LOC (workload profiles, Consumption only, no log workspace)"
  az containerapp env create -g "$RG" -n "$ENVNAME" -l "$LOC" \
    --environment-mode WorkloadProfiles --logs-destination none --only-show-errors -o none
fi
ENV_ID=$(az containerapp env show -g "$RG" -n "$ENVNAME" --query id -o tsv)

TMP=$(mktemp -d); chmod 700 "$TMP"; trap 'rm -rf "$TMP"' EXIT
python3 -I - "$ENV_FILE" "$TMP/app.yaml" "$ENV_ID" "$IMAGE" "$CPU" "$MEM" "$MIN_REPLICAS" "$LOC" <<'PY'
import json, os, re, sys
envfile, out, env_id, image, cpu, mem, minr, loc = sys.argv[1:]
pairs = []
for line in open(envfile):
    line = line.strip()
    if not line or line.startswith('#') or '=' not in line:
        continue
    k, v = line.split('=', 1)
    pairs.append((k.strip(), v.strip().strip('"').strip("'")))
pairs.append(("PORT", "8000"))
secrets, env = [], []
for k, v in pairs:
    name = re.sub(r'[^a-z0-9-]', '-', k.lower())
    secrets.append({"name": name, "value": v})
    env.append({"name": k, "secretRef": name})
probe = {"httpGet": {"path": "/api/v1/health", "port": 8000}}
doc = {
  "location": loc,
  "properties": {
    "managedEnvironmentId": env_id,
    "workloadProfileName": "Consumption",
    "configuration": {
      "activeRevisionsMode": "Single",
      "secrets": secrets,
      "ingress": {"external": True, "targetPort": 8000, "transport": "auto", "allowInsecure": False},
    },
    "template": {
      "containers": [{
        "name": "api", "image": image,
        "resources": {"cpu": float(cpu), "memory": mem},
        "env": env,
        "probes": [
          dict(type="Startup", **probe, initialDelaySeconds=5, periodSeconds=5, failureThreshold=48),
          dict(type="Liveness", **probe, periodSeconds=30, failureThreshold=3),
          dict(type="Readiness", **probe, periodSeconds=10, failureThreshold=3),
        ],
      }],
      "scale": {"minReplicas": int(minr), "maxReplicas": 1,
                "rules": [{"name": "http", "http": {"metadata": {"concurrentRequests": "50"}}}]},
    },
  },
}
fd = os.open(out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, 'w') as f:
    json.dump(doc, f)   # JSON is valid YAML
print(f"prepared {len(secrets)} env entries as secrets")
PY

if az containerapp show -g "$RG" -n "$APP" -o none 2>/dev/null; then
  log "updating $APP -> $IMAGE"
  az containerapp update -g "$RG" -n "$APP" --yaml "$TMP/app.yaml" --only-show-errors -o none
else
  log "creating $APP -> $IMAGE"
  az containerapp create -g "$RG" -n "$APP" --yaml "$TMP/app.yaml" --only-show-errors -o none
fi

FQDN=$(az containerapp show -g "$RG" -n "$APP" --query properties.configuration.ingress.fqdn -o tsv)
log "app FQDN: https://$FQDN"
ok=0; for _ in $(seq 1 40); do
  curl -fsS --max-time 30 "https://$FQDN/api/v1/health" >/dev/null 2>&1 && { ok=1; break; }; sleep 15; done
[ $ok = 1 ] || { log "not healthy at https://$FQDN"; exit 3; }
log "healthy"
python3 -I "$HERE/smoke_api.py" "https://$FQDN"
