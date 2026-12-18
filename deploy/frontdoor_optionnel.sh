#!/usr/bin/env bash
# OPTIONNEL : ajoute Azure Front Door (CDN) devant le conteneur output.
# ATTENTION : Front Door Standard a un cout fixe mensuel (verifier le prix dans le calculateur Azure).
# Pour supprimer : az afd profile delete -g rg-streaming --profile-name fd-video --yes
set -euo pipefail
RG="${RG:-rg-streaming}"
SUB_ID="$(az account show --query id -o tsv)"
SUFFIX="${SUFFIX:-$(echo "$SUB_ID" | tr -d '-' | cut -c1-6)}"
STORAGE="${STORAGE:-stvideo${SUFFIX}}"
FD="fd-video-${SUFFIX}"
EP="video-${SUFFIX}"
HOST="${STORAGE}.blob.core.windows.net"

az afd profile create -g "$RG" --profile-name "$FD" --sku Standard_AzureFrontDoor -o none
az afd endpoint create -g "$RG" --profile-name "$FD" --endpoint-name "$EP" --enabled-state Enabled -o none
az afd origin-group create -g "$RG" --profile-name "$FD" --origin-group-name og-blob \
  --probe-request-type GET --probe-protocol Https --probe-interval-in-seconds 120 --probe-path / \
  --sample-size 4 --successful-samples-required 3 --additional-latency-in-milliseconds 50 -o none
az afd origin create -g "$RG" --profile-name "$FD" --origin-group-name og-blob --origin-name blob \
  --host-name "$HOST" --origin-host-header "$HOST" --priority 1 --weight 1000 \
  --enabled-state Enabled --http-port 80 --https-port 443 -o none
az afd route create -g "$RG" --profile-name "$FD" --endpoint-name "$EP" --route-name r-video \
  --origin-group og-blob --supported-protocols Https --link-with-default-domain Enabled \
  --forwarding-protocol HttpsOnly --https-redirect Enabled -o none

H="$(az afd endpoint show -g "$RG" --profile-name "$FD" --endpoint-name "$EP" --query hostName -o tsv)"
echo "Endpoint : https://$H/output/<nom_video>/master.m3u8   (peut prendre 10-15 min pour devenir actif)"
