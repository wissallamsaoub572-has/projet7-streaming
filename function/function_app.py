"""Azure Function (declencheur Event Grid).

Quand une video est uploadee dans le conteneur "input", cette fonction lance un
Azure Container Instance qui execute l'image FFmpeg (encoder/encode.sh).
"""
import logging
import os
import re
import time
from datetime import datetime, timedelta, timezone
from urllib.parse import quote

import azure.functions as func
from azure.identity import DefaultAzureCredential
from azure.mgmt.containerinstance import ContainerInstanceManagementClient
from azure.mgmt.containerinstance.models import (
    Container,
    ContainerGroup,
    EnvironmentVariable,
    ImageRegistryCredential,
    ResourceRequests,
    ResourceRequirements,
)
from azure.storage.blob import AccountSasPermissions, ResourceTypes, generate_account_sas

app = func.FunctionApp()

VIDEO_EXTENSIONS = (".mp4", ".mov", ".mkv", ".avi", ".webm", ".m4v", ".flv", ".wmv")
INPUT_MARKER = "/containers/input/blobs/"
BLOB_CREATED = "Microsoft.Storage.BlobCreated"


def _setting(name, default=None):
    value = os.environ.get(name, default)
    if value is None or value == "":
        raise RuntimeError(f"Application Setting manquant : {name}")
    return value


def parse_blob_name(subject):
    """Extrait le nom du blob depuis le 'subject' de l'evenement Event Grid."""
    if INPUT_MARKER not in subject:
        return None
    name = subject.split(INPUT_MARKER, 1)[1]
    return name or None


def make_names(blob_name):
    """Retourne (nom du dossier de sortie, nom unique de l'ACI)."""
    stem = os.path.splitext(os.path.basename(blob_name))[0]
    out_name = re.sub(r"[^A-Za-z0-9_-]+", "_", stem).strip("_") or "video"
    aci_part = re.sub(r"[^a-z0-9]+", "-", out_name.lower()).strip("-")[:30].strip("-") or "video"
    aci_name = f"encode-{aci_part}-{int(time.time())}"
    return out_name, aci_name


def make_sas(account_name, account_key, hours=3):
    """SAS de compte (lecture/ecriture) valable quelques heures."""
    return generate_account_sas(
        account_name=account_name,
        account_key=account_key,
        resource_types=ResourceTypes(container=True, object=True),
        permission=AccountSasPermissions(read=True, write=True, create=True, list=True),
        expiry=datetime.now(timezone.utc) + timedelta(hours=hours),
    )


def build_container_group(blob_name):
    """Construit la definition du groupe de conteneurs ACI pour une video."""
    account = _setting("STORAGE_ACCOUNT_NAME")
    key = _setting("STORAGE_ACCOUNT_KEY")
    out_name, aci_name = make_names(blob_name)

    env = [
        EnvironmentVariable(name="STORAGE_ACCOUNT", value=account),
        EnvironmentVariable(name="BLOB_PATH", value=quote(blob_name, safe="/")),
        EnvironmentVariable(name="OUT_NAME", value=out_name),
        EnvironmentVariable(name="SAS_TOKEN", secure_value=make_sas(account, key)),
    ]
    container = Container(
        name="encoder",
        image=_setting("ENCODER_IMAGE"),
        resources=ResourceRequirements(
            requests=ResourceRequests(
                cpu=float(os.environ.get("ACI_CPU", "2")),
                memory_in_gb=float(os.environ.get("ACI_MEMORY_GB", "4")),
            )
        ),
        environment_variables=env,
    )

    registry_credentials = None
    if os.environ.get("REGISTRY_SERVER"):
        registry_credentials = [
            ImageRegistryCredential(
                server=_setting("REGISTRY_SERVER"),
                username=_setting("REGISTRY_USER"),
                password=_setting("REGISTRY_PASSWORD"),
            )
        ]

    group = ContainerGroup(
        location=_setting("ACI_LOCATION"),
        containers=[container],
        os_type="Linux",
        restart_policy="Never",
        image_registry_credentials=registry_credentials,
        tags={"app": "video-streaming", "video": out_name},
    )
    return aci_name, group


def handle_blob_created(subject, event_type, client=None):
    """Logique principale (separee du declencheur pour pouvoir etre testee)."""
    if event_type != BLOB_CREATED:
        logging.info("Evenement ignore (type %s)", event_type)
        return None

    blob_name = parse_blob_name(subject or "")
    if not blob_name:
        logging.info("Evenement ignore (hors conteneur input) : %s", subject)
        return None
    if not blob_name.lower().endswith(VIDEO_EXTENSIONS):
        logging.info("Fichier ignore (extension non video) : %s", blob_name)
        return None

    aci_name, group = build_container_group(blob_name)
    if client is None:
        client = ContainerInstanceManagementClient(
            DefaultAzureCredential(), _setting("SUBSCRIPTION_ID")
        )

    logging.info("Creation de l'ACI %s pour la video %s", aci_name, blob_name)
    poller = client.container_groups.begin_create_or_update(
        _setting("RESOURCE_GROUP"), aci_name, group
    )
    poller.result()
    logging.info("ACI %s demarre : l'encodage est en cours", aci_name)
    return aci_name


@app.event_grid_trigger(arg_name="event")
def on_video_uploaded(event: func.EventGridEvent) -> None:
    logging.info("Evenement recu : type=%s subject=%s", event.event_type, event.subject)
    handle_blob_created(event.subject, event.event_type)
