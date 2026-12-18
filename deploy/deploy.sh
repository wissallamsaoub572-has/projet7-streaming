#!/usr/bin/env bash
# Deploiement complet de la Tache 3 - a lancer dans AZURE CLOUD SHELL (Bash).
# Cree : stockage (input/output), Function App, droits, Event Grid.
# Peut etre relance sans danger (idempotent).
set -euo pipefail

# ============ A MODIFIER ============
# Image construite par GitHub Actions (remplace MON_USER_GITHUB par ton pseudo, en minuscules)
IMAGE="${IMAGE:-ghcr.io/MON_USER_GITHUB/video-encoder:latest}"
LOC="${LOC:-westeurope}"
RG="${RG:-rg-streaming}"
# ====================================

if [[ "$IMAGE" == *MON_USER_GITHUB* ]]; then
  echo "ERREUR : ouvre deploy.sh et remplace MON_USER_GITHUB par ton pseudo GitHub (minuscules)," >&2
  echo "         ou lance :  IMAGE=ghcr.io/ton_pseudo/video-encoder:latest ./deploy.sh" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUB_ID="$(az account show --query id -o tsv)"
SUFFIX="${SUFFIX:-$(echo "$SUB_ID" | tr -d '-' | cut -c1-6)}"
STORAGE="${STORAGE:-stvideo${SUFFIX}}"
FUNC="${FUNC:-func-video-${SUFFIX}}"
TOPIC="topic-video-${SUFFIX}"

retry() {  # retry <n> <commande...>
  local n=$1; shift; local i=1
  until "$@"; do
    if [ "$i" -ge "$n" ]; then return 1; fi
    echo "   ... nouvel essai ($i/$n) dans 20 s"; sleep 20; i=$((i+1))
  done
}

echo "== Parametres =="
echo "Abonnement : $SUB_ID"
echo "Groupe     : $RG ($LOC)"
echo "Stockage   : $STORAGE"
echo "Function   : $FUNC"
echo "Image      : $IMAGE"
echo

echo "== 1/8 Enregistrement des fournisseurs de ressources (1re fois : quelques minutes) =="
for ns in Microsoft.Storage Microsoft.Web Microsoft.ContainerInstance Microsoft.EventGrid Microsoft.Insights Microsoft.OperationalInsights; do
  az provider register --namespace "$ns" --wait -o none
done

echo "== 2/8 Groupe de ressources =="
az group create -n "$RG" -l "$LOC" -o none

echo "== 3/8 Compte de stockage + conteneurs input/output =="
az storage account create -n "$STORAGE" -g "$RG" -l "$LOC" --sku Standard_LRS --kind StorageV2 \
  --min-tls-version TLS1_2 --allow-blob-public-access true -o none
az storage account update -n "$STORAGE" -g "$RG" --allow-blob-public-access true -o none
KEY="$(az storage account keys list -g "$RG" -n "$STORAGE" --query '[0].value' -o tsv)"

az storage container create --account-name "$STORAGE" --account-key "$KEY" -n input -o none
az storage container create --account-name "$STORAGE" --account-key "$KEY" -n output -o none
az storage container set-permission --account-name "$STORAGE" --account-key "$KEY" \
  -n output --public-access blob -o none

echo "== 4/8 CORS (pour que le lecteur web puisse lire les segments) =="
az storage cors clear --services b --account-name "$STORAGE" --account-key "$KEY"
az storage cors add --services b --methods GET HEAD OPTIONS --origins "*" \
  --allowed-headers "*" --exposed-headers "*" --max-age 3600 \
  --account-name "$STORAGE" --account-key "$KEY"

echo "== 5/8 Function App =="
az functionapp create -n "$FUNC" -g "$RG" -s "$STORAGE" \
  --consumption-plan-location "$LOC" --os-type Linux \
  --runtime python --runtime-version 3.11 --functions-version 4 -o none

PRINCIPAL="$(az functionapp identity assign -n "$FUNC" -g "$RG" --query principalId -o tsv)"
RG_ID="$(az group show -n "$RG" --query id -o tsv)"
echo "   attribution du role Contributor a la Function sur le groupe $RG"
retry 6 az role assignment create --assignee-object-id "$PRINCIPAL" \
  --assignee-principal-type ServicePrincipal --role Contributor --scope "$RG_ID" -o none

SETTINGS=(
  "SUBSCRIPTION_ID=$SUB_ID"
  "RESOURCE_GROUP=$RG"
  "ACI_LOCATION=$LOC"
  "STORAGE_ACCOUNT_NAME=$STORAGE"
  "STORAGE_ACCOUNT_KEY=$KEY"
  "ENCODER_IMAGE=$IMAGE"
  "ACI_CPU=${ACI_CPU:-2}"
  "ACI_MEMORY_GB=${ACI_MEMORY_GB:-4}"
  "SCM_DO_BUILD_DURING_DEPLOYMENT=true"
  "ENABLE_ORYX_BUILD=true"
)
# Registre prive (optionnel) : REGISTRY_SERVER / REGISTRY_USER / REGISTRY_PASSWORD
if [ -n "${REGISTRY_SERVER:-}" ]; then
  SETTINGS+=("REGISTRY_SERVER=$REGISTRY_SERVER" "REGISTRY_USER=$REGISTRY_USER" "REGISTRY_PASSWORD=$REGISTRY_PASSWORD")
fi
az functionapp config appsettings set -n "$FUNC" -g "$RG" --settings "${SETTINGS[@]}" -o none

echo "== 6/8 Deploiement du code de la Function =="
rm -f /tmp/function.zip
( cd "$SCRIPT_DIR/../function" && zip -qr /tmp/function.zip function_app.py host.json requirements.txt )
retry 3 az functionapp deployment source config-zip -g "$RG" -n "$FUNC" \
  --src /tmp/function.zip --build-remote true --timeout 600 -o none

echo "   verification que la fonction est bien enregistree..."
FOUND=""
for i in $(seq 1 12); do
  FOUND="$(az functionapp function list -g "$RG" -n "$FUNC" --query "[?contains(name,'on_video_uploaded')].name" -o tsv 2>/dev/null || true)"
  [ -n "$FOUND" ] && break
  sleep 15
done
if [ -z "$FOUND" ]; then
  echo "ERREUR : la fonction on_video_uploaded n'apparait pas. Regarde le portail : Function App > Deployment Center > Logs." >&2
  exit 1
fi
echo "   OK : $FOUND"

echo "== 7/8 Event Grid : BlobCreated (conteneur input) -> Function =="
STORAGE_ID="$(az storage account show -n "$STORAGE" -g "$RG" --query id -o tsv)"
if ! az eventgrid system-topic show -n "$TOPIC" -g "$RG" -o none 2>/dev/null; then
  az eventgrid system-topic create -n "$TOPIC" -g "$RG" --source "$STORAGE_ID" \
    --topic-type microsoft.storage.storageaccounts -l "$LOC" -o none
fi
FUNC_ID="$(az functionapp show -n "$FUNC" -g "$RG" --query id -o tsv)"
retry 5 az eventgrid system-topic event-subscription create -n sub-input -g "$RG" \
  --system-topic-name "$TOPIC" \
  --endpoint-type azurefunction --endpoint "$FUNC_ID/functions/on_video_uploaded" \
  --included-event-types Microsoft.Storage.BlobCreated \
  --subject-begins-with /blobServices/default/containers/input/ -o none

echo "== 8/8 Termine =="
cat <<MSG

Tout est pret.

  Tester (upload d'une video) :
    az storage blob upload --account-name $STORAGE --account-key "\$(az storage account keys list -g $RG -n $STORAGE --query '[0].value' -o tsv)" \\
       -c input -f ma_video.mp4 -n ma_video.mp4 --overwrite

  Suivre l'encodage :
    az container list -g $RG -o table
    az container logs -g $RG -n <nom_du_container_encode-...>

  URL de lecture (apres la fin de l'encodage) :
    https://$STORAGE.blob.core.windows.net/output/ma_video/master.m3u8

MSG
