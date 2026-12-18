#!/usr/bin/env bash
# Usage : ./cleanup.sh aci   -> supprime seulement les conteneurs d'encodage termines
#         ./cleanup.sh all   -> supprime TOUT le groupe de ressources (arrete toute facturation)
set -euo pipefail
RG="${RG:-rg-streaming}"
case "${1:-}" in
  aci)
    az container list -g "$RG" --query "[?starts_with(name,'encode-')].name" -o tsv | while read -r n; do
      [ -n "$n" ] && az container delete -g "$RG" -n "$n" --yes -o none && echo "supprime : $n"
    done ;;
  all)
    read -r -p "Supprimer TOUT le groupe $RG ? (oui/non) " rep
    [ "$rep" = "oui" ] && az group delete -n "$RG" --yes --no-wait && echo "suppression lancee" ;;
  *) echo "Usage : $0 aci|all"; exit 1 ;;
esac
