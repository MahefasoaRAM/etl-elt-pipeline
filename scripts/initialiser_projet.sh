#!/usr/bin/env bash

set -Eeuo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"

COMPOSE=(docker compose)
MAX_ATTEMPTS=60

log() {
    printf '\n[%s] %s\n' "$(date '+%H:%M:%S')" "$*"
}

fail() {
    printf '\nERREUR : %s\n' "$*" >&2
    exit 1
}

[[ -f .env ]] || fail "Le fichier .env est absent. Copie .env.example vers .env puis complète ses valeurs."
[[ -f docker-compose.yml ]] || fail "docker-compose.yml est absent."
[[ -f scripts/entrepot.sql ]] || fail "scripts/entrepot.sql est absent."
[[ -f scripts/load_livraison.sql ]] || fail "scripts/load_livraison.sql est absent."
[[ -f scripts/vues.sql ]] || fail "scripts/vues.sql est absent."
[[ -f scripts/metabase_init.sql ]] || fail "scripts/metabase_init.sql est absent."

set -a
# Le fichier .env est volontairement chargé ici pour transmettre les variables
# Metabase au script SQL exécuté dans PostgreSQL.
source ./.env
set +a

[[ -n "${METABASE_DB_USER:-}" ]] || fail "METABASE_DB_USER est absent du fichier .env."
[[ -n "${METABASE_DB_PASSWORD:-}" ]] || fail "METABASE_DB_PASSWORD est absent du fichier .env."
[[ -n "${MB_ENCRYPTION_SECRET_KEY:-}" ]] || fail "MB_ENCRYPTION_SECRET_KEY est absent du fichier .env."

log "Démarrage de PostgreSQL et SeaweedFS"
"${COMPOSE[@]}" up -d postgres seaweedfs

log "Attente de PostgreSQL"
for ((attempt = 1; attempt <= MAX_ATTEMPTS; attempt++)); do
    if "${COMPOSE[@]}" exec -T postgres sh -c \
        'pg_isready -U "$POSTGRES_USER" -d postgres' >/dev/null 2>&1; then
        break
    fi
    [[ "$attempt" -lt "$MAX_ATTEMPTS" ]] || fail "PostgreSQL ne devient pas disponible. Consulte : docker compose logs postgres"
    sleep 2
done

log "Attente de SeaweedFS"
for ((attempt = 1; attempt <= MAX_ATTEMPTS; attempt++)); do
    if curl -sS --connect-timeout 2 http://127.0.0.1:9333/cluster/status >/dev/null 2>&1; then
        break
    fi
    [[ "$attempt" -lt "$MAX_ATTEMPTS" ]] || fail "SeaweedFS ne devient pas disponible. Consulte : docker compose logs seaweedfs"
    sleep 2
done

log "Vérification de la base PostgreSQL"
database_exists=$("${COMPOSE[@]}" exec -T postgres sh -c \
    'psql -U "$POSTGRES_USER" -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = '\''$POSTGRES_DB'\'';"' \
    | tr -d '[:space:]')

if [[ "$database_exists" == "1" ]]; then
    log "La base cible existe déjà."
else
    log "La base cible est absente ; création de la base."
    "${COMPOSE[@]}" exec -T postgres sh -c \
        'createdb -U "$POSTGRES_USER" "$POSTGRES_DB"'
fi

log "Vérification de l'entrepôt PostgreSQL"
schema_ready=$("${COMPOSE[@]}" exec -T postgres sh -c \
    'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc "SELECT EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = '\''public'\'' AND table_name = '\''dim_date'\'');"' \
    | tr -d '[:space:]')

if [[ "$schema_ready" == "t" ]]; then
    log "Les tables de l'entrepôt existent déjà ; le SQL est ignoré."
else
    log "Création des tables avec scripts/entrepot.sql"
    "${COMPOSE[@]}" exec -T postgres \
        sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' \
        < scripts/entrepot.sql
fi

log "Installation du chargement des livraisons"
"${COMPOSE[@]}" exec -T postgres \
    sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' \
    < scripts/load_livraison.sql

log "Création ou mise à jour des vues"
"${COMPOSE[@]}" exec -T postgres \
    sh -c 'psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' \
    < scripts/vues.sql

log "Configuration du rôle PostgreSQL en lecture seule pour Metabase"
"${COMPOSE[@]}" exec -T \
    -e "METABASE_DB_USER=${METABASE_DB_USER}" \
    -e "METABASE_DB_PASSWORD=${METABASE_DB_PASSWORD}" \
    postgres \
    sh -c 'psql -v ON_ERROR_STOP=1 \
        -v METABASE_DB_USER="$METABASE_DB_USER" \
        -v METABASE_DB_PASSWORD="$METABASE_DB_PASSWORD" \
        -U "$POSTGRES_USER" -d "$POSTGRES_DB"' \
    < scripts/metabase_init.sql

log "Création et alimentation du bucket S3"
"${COMPOSE[@]}" run --rm --build depot-s3 \
    python scripts/depot_s3.py --include-supplementaires

log "Démarrage du watcher S3, de NiFi et de Metabase"
"${COMPOSE[@]}" up -d --build depot-s3-watcher nifi metabase

log "Initialisation terminée"
"${COMPOSE[@]}" ps
