#!/usr/bin/env bash
# Tâche 1 : vérifie que FFmpeg et les encodeurs utilisés sont disponibles
set -euo pipefail
command -v ffmpeg >/dev/null || { echo "FFmpeg n'est pas installé sur cette machine." >&2; exit 1; }
ffmpeg -version | sed -n 1p
for enc in libx264 aac; do
  if ffmpeg -hide_banner -encoders 2>/dev/null | grep -Eq "^ [A-Z.]{6} $enc "; then
    echo "OK : encodeur $enc"
  else
    echo "MANQUANT : encodeur $enc" >&2; exit 1
  fi
done
