# Projet 7 – Tâche 3 : intégration des outils open source avec Azure

Pipeline automatique de streaming vidéo (VOD) :

```
Upload → Blob Storage (input) → Event Grid → Azure Function
       → Azure Container Instance (FFmpeg, HLS 720p + 480p)
       → Blob Storage (output) → (Front Door, optionnel) → Lecteur hls.js
```

**Aucune installation locale n'est nécessaire** (ni Docker, ni Azure CLI) : l'image est construite par GitHub Actions et tout le déploiement se fait depuis Azure Cloud Shell, dans le navigateur.

## Contenu du dépôt

| Dossier / fichier | Rôle |
|---|---|
| `encoder/Dockerfile`, `encoder/encode.sh` | Image FFmpeg + script d'encodage HLS |
| `.github/workflows/build-encoder.yml` | Construit et publie l'image (GitHub Container Registry) |
| `function/` | Azure Function (déclencheur Event Grid) qui lance le conteneur |
| `deploy/deploy.sh` | Déploie toute l'infrastructure (à lancer dans Cloud Shell) |
| `deploy/cleanup.sh` | Nettoyage (conteneurs terminés ou tout le groupe) |
| `deploy/frontdoor_optionnel.sh` | Distribution via Azure Front Door (optionnel, payant) |
| `web/test.html` | Page de test du lecteur adaptatif |
| `docs/GUIDE_KHAOULA.md` | Guide d'intégration upload + lecteur pour la Tâche 4 |

## Prérequis

- Un abonnement Azure (Azure for Students convient) – <https://portal.azure.com>
- Un compte GitHub
- Un navigateur. C'est tout.

## Étape 1 – Construire l'image FFmpeg avec GitHub (sans Docker)

> `az acr build` est bloqué sur les abonnements « Azure for Students » / crédits gratuits ; on passe donc par GitHub Actions.

1. Sur GitHub : **New repository** → nom `projet7-streaming` → **Public** → Create.
2. Envoie tout le contenu de ce dossier dans le dépôt, **y compris le dossier caché `.github`**.
   - Avec Git (recommandé) :
     ```bash
     git init && git add . && git commit -m "Tache 3"
     git branch -M main
     git remote add origin https://github.com/TON_PSEUDO/projet7-streaming.git
     git push -u origin main
     ```
   - Ou via le site : *Add file → Upload files*. Si le dossier `.github` n'est pas pris, crée le fichier avec *Add file → Create new file* en tapant le nom `.github/workflows/build-encoder.yml` et colle son contenu.
3. Onglet **Actions** → le workflow `build-encoder` se lance (sinon : *Run workflow*). Attends la coche verte (1 à 3 minutes).
4. **Rendre l'image publique** (indispensable, sinon Azure ne pourra pas la télécharger) :
   GitHub → ton profil → **Packages** → `video-encoder` → **Package settings** → *Danger Zone* → **Change visibility → Public**.
5. Ton image est : `ghcr.io/ton_pseudo/video-encoder:latest` (pseudo en **minuscules**).

📸 Capture : workflow vert + package public.

## Étape 2 – Déployer sur Azure (Cloud Shell)

1. Va sur <https://portal.azure.com>, clique sur l'icône **Cloud Shell** (`>_`, en haut) → choisis **Bash**. (Au premier lancement, accepte la création du stockage Cloud Shell.)
2. Clique sur **Manage files → Upload** et envoie `projet7-tache3.zip`, puis :
   ```bash
   unzip -o projet7-tache3.zip -d projet7 && cd projet7/projet7-tache3
   sed -i 's/\r$//' deploy/*.sh encoder/encode.sh      # sécurité si les fichiers viennent de Windows
   chmod +x deploy/*.sh
   ```
3. Lance le déploiement (remplace `ton_pseudo`) :
   ```bash
   IMAGE=ghcr.io/ton_pseudo/video-encoder:latest ./deploy/deploy.sh
   ```
   Compte 5 à 10 minutes (la première fois, l'enregistrement des fournisseurs Azure est le plus long). Le script affiche 8 étapes et, à la fin, le nom du stockage et l'URL de lecture.
   - **Région** : si Azure refuse la région (politique de l'abonnement étudiant), relance avec une autre : `LOC=northeurope IMAGE=... ./deploy/deploy.sh`.
   - Le script peut être relancé sans danger en cas d'erreur.

📸 Captures : sortie du script (« Tout est pret »), groupe `rg-streaming` avec ses ressources, abonnement Event Grid `sub-input`.

## Étape 3 – Tester le pipeline

1. Dans Cloud Shell, récupère une vidéo (ou envoie la tienne avec *Manage files → Upload*) :
   ```bash
   curl -L -o ma_video.mp4 "https://download.blender.org/durian/trailer/sintel_trailer-480p.mp4"
   ```
2. Envoie-la dans `input` (remplace `STORAGE` par le nom affiché par le script, ex. `stvideo1a2b3c`) :
   ```bash
   RG=rg-streaming
   KEY=$(az storage account keys list -g $RG -n STORAGE --query '[0].value' -o tsv)
   az storage blob upload --account-name STORAGE --account-key "$KEY" -c input -f ma_video.mp4 -n ma_video.mp4 --overwrite
   ```
3. Après 1 à 2 minutes, un conteneur `encode-...` apparaît :
   ```bash
   az container list -g $RG -o table
   az container logs -g $RG -n encode-ma-video-XXXXXXXXXX
   ```
   La dernière ligne `RESULT ...` donne les durées (téléchargement, encodage, envoi) et les tailles : **c'est ce qui sert à remplir le tableau de mesures**.
4. Vérifie la sortie :
   ```bash
   az storage blob list --account-name STORAGE --account-key "$KEY" -c output --prefix ma_video/ -o table
   ```
   Tu dois voir `master.m3u8`, `stream_0.m3u8`, `stream_1.m3u8` et les segments `seg_*.ts`.
5. Lis la vidéo : ouvre `web/test.html` (double-clic sur ton PC) et colle l'URL
   `https://STORAGE.blob.core.windows.net/output/ma_video/master.m3u8`.
   Dans **F12 → Réseau → Débit limité (Slow 3G)**, tu verras le lecteur passer de 720p à 480p.

📸 Captures : `az container list` (état *Terminated*, code de sortie 0), logs avec `RESULT`, contenu de `output`, lecteur + changement de qualité.

## Étape 4 – Mesures pour le rapport

Envoie 3 vidéos (≈ 30 s, ≈ 3 min, ≈ 10 min) et remplis, avec la ligne `RESULT` de chaque conteneur :

| Vidéo | Durée | Taille source (`input_bytes`) | Temps d'encodage (`encode_s`) | Taille sortie (`output_bytes`) | Temps total (`total_s`) | Démarrage du streaming (DevTools) |
|---|---|---|---|---|---|---|
| Courte | | | | | | |
| Moyenne | | | | | | |
| Longue | | | | | | |

Pistes d'analyse : l'encodage est limité par le CPU de l'ACI (2 vCPU par défaut, modifiable avec `ACI_CPU` / `ACI_MEMORY_GB`) ; la sortie contient deux qualités, donc elle est plus lourde que la source ; un CDN réduit le temps de démarrage pour les lectures suivantes.

## Étape 5 (optionnelle) – CDN avec Azure Front Door

```bash
./deploy/frontdoor_optionnel.sh
```
Front Door Standard a un **coût fixe mensuel** : supprime-le après la démonstration (`az afd profile delete -g rg-streaming --profile-name fd-video-XXXXXX --yes`). Sans lui, le lecteur fonctionne déjà, directement depuis Blob Storage.

## Nettoyage (important pour préserver ton crédit)

```bash
./deploy/cleanup.sh aci     # supprime les conteneurs d'encodage terminés
./deploy/cleanup.sh all     # supprime TOUT (à faire quand le projet est rendu)
```

## Dépannage

| Symptôme | Cause probable | Solution |
|---|---|---|
| `deploy.sh` : « remplace MON_USER_GITHUB » | variable `IMAGE` absente | lancer `IMAGE=ghcr.io/ton_pseudo/video-encoder:latest ./deploy/deploy.sh` |
| `MissingSubscriptionRegistration` | fournisseur non enregistré | relancer `deploy.sh` (il les enregistre) |
| `RequestDisallowedByPolicy` / région refusée | politique de l'abonnement | essayer `LOC=northeurope` (ou `francecentral`, `uksouth`) |
| Création du stockage refusée à cause de l'accès public | politique de l'école | demander à l'enseignant, ou utiliser Front Door avec un accès contrôlé |
| Aucun conteneur `encode-...` après l'upload | extension non vidéo, ou abonnement Event Grid absent | vérifier l'extension ; portail → Function App → Monitor → Logs ; relancer `deploy.sh` |
| Le conteneur échoue (`ImagePullBackOff`, `Failed`) | image GitHub encore privée | rendre le package **public** (étape 1.4) |
| `QuotaExceeded` à la création de l'ACI | quota de vCPU de la région | `ACI_CPU=1 ACI_MEMORY_GB=2` dans les paramètres de la Function, ou autre région |
| `master.m3u8` introuvable (404) | encodage pas fini | regarder `az container logs` |
| Le lecteur ne charge pas (erreur CORS / 403) | conteneur `output` privé | relancer `deploy.sh` (il règle accès public + CORS) |
