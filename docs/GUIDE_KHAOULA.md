# Guide d'intégration pour Khaoula (Tâche 4)

Ce guide explique comment la plateforme (upload, lecteur) se branche sur le pipeline de la Tâche 3.

## 1. Principe

1. Ton application envoie la vidéo dans le conteneur **`input`** du compte de stockage.
2. Dès que l'upload est terminé, le pipeline s'exécute **tout seul** (Event Grid → Function → Container FFmpeg).
3. Au bout de quelques minutes, la vidéo encodée est disponible dans le conteneur **`output`**, dans un dossier portant le nom de la vidéo.

Tu n'appelles **aucune API** : il suffit d'écrire dans `input` et de lire dans `output`.

## 2. Envoyer une vidéo (upload)

Extensions acceptées : `.mp4 .mov .mkv .avi .webm .m4v .flv .wmv` (les autres fichiers sont ignorés).

**Ne mets jamais la clé du compte dans le navigateur.** Le serveur de l'application génère un SAS court (30 min, écriture seule) pour un nom de fichier donné :

```python
from datetime import datetime, timedelta, timezone
from urllib.parse import quote
from azure.storage.blob import BlobSasPermissions, generate_blob_sas

def upload_url(account, key, filename):
    sas = generate_blob_sas(
        account_name=account, container_name="input", blob_name=filename,
        account_key=key,
        permission=BlobSasPermissions(create=True, write=True),
        expiry=datetime.now(timezone.utc) + timedelta(minutes=30),
    )
    return f"https://{account}.blob.core.windows.net/input/{quote(filename)}?{sas}"
```

Le client envoie ensuite le fichier avec un simple `PUT` :

```bash
curl -X PUT -H "x-ms-blob-type: BlockBlob" --data-binary @ma_video.mp4 "<upload_url>"
```

(Test rapide sans code : `az storage blob upload -c input -f ma_video.mp4 -n ma_video.mp4 ...` ou le portail Azure → Storage account → Containers → `input` → Upload.)

## 3. Retrouver l'URL de lecture

Le dossier de sortie porte le **nom du fichier sans extension**, où chaque caractère autre que lettre, chiffre, `_` ou `-` est remplacé par `_` :

| Fichier envoyé | URL du flux |
|---|---|
| `ma_video.mp4` | `https://<STORAGE>.blob.core.windows.net/output/ma_video/master.m3u8` |
| `Mon Film (v2).mp4` | `https://<STORAGE>.blob.core.windows.net/output/Mon_Film_v2/master.m3u8` |

Règle en Python : `re.sub(r"[^A-Za-z0-9_-]+", "_", nom_sans_extension).strip("_")`.

## 4. Savoir si la vidéo est prête

Le fichier `master.m3u8` est envoyé **en dernier**. Fais donc une requête `HEAD` (ou `GET`) dessus :

- `404` → encodage en cours (compte 1 à 10 minutes selon la durée de la vidéo) ;
- `200` → la vidéo est prête, on peut la lire.

## 5. Lecteur web

```html
<video id="v" controls playsinline></video>
<script src="https://cdn.jsdelivr.net/npm/hls.js@1.5.17/dist/hls.min.js"></script>
<script>
  const url = "https://<STORAGE>.blob.core.windows.net/output/ma_video/master.m3u8";
  const video = document.getElementById("v");
  if (Hls.isSupported()) {
    const hls = new Hls(); hls.loadSource(url); hls.attachMedia(video);
  } else if (video.canPlayType("application/vnd.apple.mpegurl")) {
    video.src = url;   // Safari
  }
</script>
```

Le streaming adaptatif est automatique : le lecteur choisit entre **720p** et **480p** selon la bande passante. Une page de test complète est fournie dans `web/test.html`.

## 6. Informations à demander à Wissal

- le **nom du compte de stockage** (`<STORAGE>`), affiché à la fin de `deploy.sh` ;
- la **clé** du compte (uniquement pour le serveur, jamais dans le code du navigateur).
