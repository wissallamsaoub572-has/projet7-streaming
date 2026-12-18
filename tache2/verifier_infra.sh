#!/usr/bin/env bash
# Tâche 2 : affiche l'infrastructure créée par deploy/deploy.sh (Azure Cloud Shell)
set -euo pipefail
RG="${RG:-rg-streaming}"
SUB_ID="$(az account show --query id -o tsv)"
SUFFIX="${SUFFIX:-$(echo "$SUB_ID" | tr -d '-' | cut -c1-6)}"
STORAGE="${STORAGE:-stvideo${SUFFIX}}"
FUNC="${FUNC:-func-video-${SUFFIX}}"

echo "== Ressources du groupe $RG =="
az resource list -g "$RG" -o table
echo "== Conteneurs de $STORAGE =="
KEY="$(az storage account keys list -g "$RG" -n "$STORAGE" --query '[0].value' -o tsv)"
az storage container list --account-name "$STORAGE" --account-key "$KEY" \
  --query "[].{nom:name, accesPublic:properties.publicAccess}" -o table
echo "== Identité managée de $FUNC =="
az functionapp identity show -g "$RG" -n "$FUNC" -o table
