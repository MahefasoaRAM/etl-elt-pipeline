#!/usr/bin/env python3
from __future__ import annotations
import argparse
import mimetypes
import os
import time
from pathlib import Path
import boto3
from botocore.client import Config
from botocore.exceptions import ClientError

PROJECT_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_ENDPOINT = "http://localhost:8333"
DEFAULT_BUCKET = "etl-data"

def load_local_env() -> None:
    """Charge les variables simples du fichier .env sans afficher leurs valeurs."""
    env_file = PROJECT_ROOT / ".env"
    if not env_file.exists():
        return
    for raw_line in env_file.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip("'\""))

def build_s3_client(endpoint: str):
    load_local_env()
    access_key = os.getenv("S3_ACCESS_KEY")
    secret_key = os.getenv("S3_SECRET_KEY")
    if not access_key or not secret_key:
        raise RuntimeError("S3_ACCESS_KEY et S3_SECRET_KEY doivent être définies")
    return boto3.client(
        "s3",
        endpoint_url=endpoint,
        aws_access_key_id=access_key,
        aws_secret_access_key=secret_key,
        region_name="us-east-1",
        config=Config(s3={"addressing_style": "path"}),
    )

def ensure_bucket(s3, bucket: str) -> None:
    try:
        s3.head_bucket(Bucket=bucket)
    except ClientError as error:
        status = error.response.get("ResponseMetadata", {}).get("HTTPStatusCode")
        if status not in (404, 403):
            raise
        if status == 403:
            raise RuntimeError(f"Le compartiment {bucket!r} existe mais est inaccessible") from error
        s3.create_bucket(Bucket=bucket)
        print(f"Compartiment créé : {bucket}")

def collect_files(include_supplementaires: bool) -> list[tuple[Path, str]]:
    sources = [(PROJECT_ROOT / "referentiels", "incoming/referentiels")]
    sources.append((PROJECT_ROOT / "livraisons", "incoming/livraisons"))
    if include_supplementaires:
        sources.append(
            (PROJECT_ROOT / "livraisons_supplementaires", "incoming/livraisons")
        )
    files: list[tuple[Path, str]] = []
    for directory, prefix in sources:
        if not directory.exists():
            raise FileNotFoundError(f"Dossier absent : {directory}")
        for path in sorted(item for item in directory.iterdir() if item.is_file()):
            files.append((path, f"{prefix}/{path.name}"))
    return files

def upload_files(
    s3,
    bucket: str,
    files: list[tuple[Path, str]],
    interval: float,
    force: bool,
    log_existing: bool = True,
) -> None:
    for position, (path, key) in enumerate(files, start=1):
        if not force:
            try:
                s3.head_object(Bucket=bucket, Key=key)
                if log_existing:
                    print(f"[{position}/{len(files)}] déjà présent : {key}")
                continue
            except ClientError as error:
                status = error.response.get("ResponseMetadata", {}).get("HTTPStatusCode")
                if status != 404:
                    raise
        content_type = mimetypes.guess_type(path.name)[0] or "application/octet-stream"
        s3.upload_file(
            str(path),
            bucket,
            key,
            ExtraArgs={"ContentType": content_type},
        )
        print(f"[{position}/{len(files)}] déposé : s3://{bucket}/{key}")
        if interval > 0 and position < len(files):
            time.sleep(interval)

def watch_and_upload(
    endpoint: str,
    bucket: str,
    include_supplementaires: bool,
    watch_interval: float,
) -> None:
    """Surveille les dossiers montés et dépose les nouveaux fichiers dans S3."""
    s3 = None
    while True:
        try:
            if s3 is None:
                s3 = build_s3_client(endpoint)
            ensure_bucket(s3, bucket)
            files = collect_files(include_supplementaires)

            # On attend qu'un fichier ait au moins un cycle d'observation
            # pour éviter d'envoyer une copie encore en cours.
            now = time.time()
            stable_files = [
                (path, key)
                for path, key in files
                if now - path.stat().st_mtime >= watch_interval
            ]
            upload_files(
                s3,
                bucket,
                stable_files,
                interval=0,
                force=False,
                log_existing=False,
            )
        except Exception as error:
            print(f"Erreur du watcher S3 : {error}", flush=True)
            s3 = None
        time.sleep(watch_interval)

def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--endpoint", default=os.getenv("S3_ENDPOINT", DEFAULT_ENDPOINT))
    parser.add_argument("--bucket", default=os.getenv("S3_BUCKET", DEFAULT_BUCKET))
    parser.add_argument("--interval", type=float, default=0.0, help="secondes entre deux fichiers")
    parser.add_argument(
        "--include-supplementaires",
        action="store_true",
        help="inclure les fichiers supplémentaires dans incoming/livraisons",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="réenvoyer les objets déjà présents",
    )
    parser.add_argument(
        "--watch",
        action="store_true",
        help="surveiller les dossiers et déposer automatiquement les nouveaux fichiers",
    )
    parser.add_argument(
        "--watch-interval",
        type=float,
        default=10.0,
        help="intervalle de surveillance en secondes",
    )
    return parser.parse_args()

def main() -> None:
    args = parse_args()
    if args.watch:
        watch_and_upload(
            args.endpoint,
            args.bucket,
            args.include_supplementaires,
            args.watch_interval,
        )
        return

    files = collect_files(args.include_supplementaires)
    s3 = build_s3_client(args.endpoint)
    ensure_bucket(s3, args.bucket)
    print(f"Endpoint : {args.endpoint}")
    print(f"Fichiers à traiter : {len(files)}")
    upload_files(s3, args.bucket, files, args.interval, args.force)

if __name__ == "__main__":
    main()
