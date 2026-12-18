#!/usr/bin/env bash
# encode.sh - telecharge une video depuis Blob Storage (input), l'encode en HLS
# adaptatif (720p + 480p) avec FFmpeg, puis envoie le resultat dans Blob Storage (output).
#
# Variables d'environnement (fournies par l'Azure Function) :
#   STORAGE_ACCOUNT  nom du compte de stockage
#   BLOB_PATH        chemin de la video dans le conteneur "input" (deja encode pour une URL)
#   OUT_NAME         nom du dossier de sortie dans "output"
#   SAS_TOKEN        jeton SAS (sans le "?")
# Optionnel : BLOB_BASE_URL (tests), WORK_DIR
set -euo pipefail

: "${STORAGE_ACCOUNT:?STORAGE_ACCOUNT manquant}"
: "${BLOB_PATH:?BLOB_PATH manquant}"
: "${OUT_NAME:?OUT_NAME manquant}"
: "${SAS_TOKEN:?SAS_TOKEN manquant}"

BASE="${BLOB_BASE_URL:-https://${STORAGE_ACCOUNT}.blob.core.windows.net}"
WORK="${WORK_DIR:-/tmp/work}"
SRC="$WORK/source"
OUT="$WORK/out"
rm -rf "$WORK"
mkdir -p "$OUT"

echo "[encode] Video : ${BLOB_PATH}  ->  output/${OUT_NAME}/"

# 1) Telechargement ---------------------------------------------------------
T0=$(date +%s)
curl -fsSL --retry 3 --retry-delay 5 -o "$SRC" "${BASE}/input/${BLOB_PATH}?${SAS_TOKEN}"
T1=$(date +%s)
IN_BYTES=$(stat -c %s "$SRC")
echo "[encode] Telechargement OK (${IN_BYTES} octets)"

# 2) Analyse ----------------------------------------------------------------
HAS_VIDEO=$(ffprobe -v error -select_streams v:0 -show_entries stream=codec_type -of csv=p=0 "$SRC" | head -n1 || true)
if [ -z "$HAS_VIDEO" ]; then
  echo "[encode] ERREUR : le fichier ne contient pas de piste video." >&2
  exit 2
fi
HAS_AUDIO=$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_type -of csv=p=0 "$SRC" | head -n1 || true)

# 3) Encodage HLS adaptatif -------------------------------------------------
FILTER="[0:v:0]split=2[v1][v2];[v1]scale=-2:720[v720];[v2]scale=-2:480[v480]"
VIDEO_OPTS=(
  -c:v libx264 -preset veryfast -pix_fmt yuv420p
  -force_key_frames "expr:gte(t,n_forced*6)"
  -b:v:0 2800k -maxrate:v:0 3000k -bufsize:v:0 6000k
  -b:v:1 1400k -maxrate:v:1 1500k -bufsize:v:1 3000k
)
HLS_OPTS=(
  -f hls -hls_time 6 -hls_playlist_type vod -hls_flags independent_segments
  -hls_segment_filename "$OUT/seg_%v_%03d.ts"
  -master_pl_name master.m3u8
)

if [ -n "$HAS_AUDIO" ]; then
  echo "[encode] Piste audio detectee"
  ffmpeg -hide_banner -loglevel warning -y -i "$SRC" -filter_complex "$FILTER" \
    -map "[v720]" -map "[v480]" -map 0:a:0 -map 0:a:0 \
    "${VIDEO_OPTS[@]}" -c:a aac -b:a 128k -ac 2 \
    "${HLS_OPTS[@]}" -var_stream_map "v:0,a:0 v:1,a:1" \
    "$OUT/stream_%v.m3u8"
else
  echo "[encode] Pas de piste audio : encodage video seul"
  ffmpeg -hide_banner -loglevel warning -y -i "$SRC" -filter_complex "$FILTER" \
    -map "[v720]" -map "[v480]" \
    "${VIDEO_OPTS[@]}" \
    "${HLS_OPTS[@]}" -var_stream_map "v:0 v:1" \
    "$OUT/stream_%v.m3u8"
fi
T2=$(date +%s)
OUT_BYTES=$(du -sb "$OUT" | cut -f1)
echo "[encode] Encodage OK (${OUT_BYTES} octets)"

# 4) Envoi vers output (segments d'abord, master.m3u8 en dernier) -----------
ctype() {
  case "$1" in
    *.m3u8) echo "application/vnd.apple.mpegurl" ;;
    *.ts)   echo "video/mp2t" ;;
    *)      echo "application/octet-stream" ;;
  esac
}
upload() {
  local f="$1" b
  b=$(basename "$f")
  curl -fsS --retry 3 --retry-delay 5 -o /dev/null -X PUT \
    -H "x-ms-version: 2021-08-06" \
    -H "x-ms-blob-type: BlockBlob" \
    -H "x-ms-blob-content-type: $(ctype "$b")" \
    -H "x-ms-blob-cache-control: public, max-age=3600" \
    --data-binary @"$f" \
    "${BASE}/output/${OUT_NAME}/${b}?${SAS_TOKEN}"
  echo "[encode] envoye : ${b}"
}
for f in "$OUT"/*.ts; do upload "$f"; done
for f in "$OUT"/stream_*.m3u8; do upload "$f"; done
upload "$OUT/master.m3u8"
T3=$(date +%s)

echo "[encode] TERMINE -> ${BASE}/output/${OUT_NAME}/master.m3u8"
echo "RESULT download_s=$((T1-T0)) encode_s=$((T2-T1)) upload_s=$((T3-T2)) total_s=$((T3-T0)) input_bytes=${IN_BYTES} output_bytes=${OUT_BYTES}"
