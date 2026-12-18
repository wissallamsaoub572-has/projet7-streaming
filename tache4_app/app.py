"""Tâche 4 : upload de vidéos et lecture adaptative (branché sur le pipeline de la Tâche 3)."""
import os
import re
import time

from azure.storage.blob import BlobServiceClient, ContentSettings
from flask import Flask, abort, jsonify, render_template, request

ACCOUNT = os.environ["STORAGE_ACCOUNT_NAME"]
KEY = os.environ["STORAGE_ACCOUNT_KEY"]  # reste côté serveur, jamais dans le navigateur
BASE = f"https://{ACCOUNT}.blob.core.windows.net"
EXTENSIONS = (".mp4", ".mov", ".mkv", ".avi", ".webm", ".m4v", ".flv", ".wmv")

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = 500 * 1024 * 1024  # 500 Mo
storage = BlobServiceClient(account_url=BASE, credential=KEY)


def safe_name(filename):
    """Nom unique, même règle de nettoyage que la Function (make_names)."""
    stem, ext = os.path.splitext(os.path.basename(filename))
    stem = re.sub(r"[^A-Za-z0-9_-]+", "_", stem).strip("_") or "video"
    return f"{stem}_{int(time.time())}", ext.lower()


def playback_url(name):
    return f"{BASE}/output/{name}/master.m3u8"


def is_ready(name):
    # master.m3u8 est envoyé en dernier : s'il existe, le flux est complet
    return storage.get_blob_client("output", f"{name}/master.m3u8").exists()


@app.get("/")
def index():
    names = [p.name.rstrip("/") for p in
             storage.get_container_client("output").walk_blobs(delimiter="/")]
    return render_template("index.html", videos=sorted(names))


@app.post("/upload")
def upload():
    f = request.files.get("video")
    if not f or not f.filename.lower().endswith(EXTENSIONS):
        return jsonify(error="Fichier vidéo non pris en charge."), 400
    name, ext = safe_name(f.filename)
    storage.get_blob_client("input", name + ext).upload_blob(
        f.stream, content_settings=ContentSettings(content_type=f.mimetype))
    return jsonify(name=name)


@app.get("/status/<name>")
def status(name):
    if not re.fullmatch(r"[A-Za-z0-9_-]+", name):
        abort(400)
    return jsonify(ready=is_ready(name), url=playback_url(name))


if __name__ == "__main__":
    app.run(host="127.0.0.1", port=5000)
