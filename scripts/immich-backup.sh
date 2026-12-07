#!/bin/bash
# Sauvegarde d'Immich : base de données + photos + configuration
set -euo pipefail

DEST=/mnt/backup/immich
DATE=$(date +%F)
APP=/home/tech22/immich-app   # adapter au nom d'utilisateur

if ! mountpoint -q /mnt/backup; then
  echo "$(date) : /mnt/backup n'est pas monté, sauvegarde annulée" >&2
  exit 1
fi

mkdir -p "$DEST/db" "$DEST/library" "$DEST/config" "$DEST/deleted"

# 1. Base de données
docker exec -t immich_postgres pg_dumpall --clean --if-exists --username=postgres | gzip > "$DEST/db/immich-db-$DATE.sql.gz"

# 2. Photos (les fichiers supprimés sont gardés 30 jours)
rsync -a --delete --backup --backup-dir="$DEST/deleted/$DATE" /srv/immich/library/ "$DEST/library/"

# 3. Configuration
cp "$APP/docker-compose.yml" "$APP/.env" "$DEST/config/"

# 4. Nettoyage
find "$DEST/db" -name 'immich-db-*.sql.gz' -mtime +14 -delete
find "$DEST/deleted" -mindepth 1 -maxdepth 1 -mtime +30 -exec rm -rf {} +

echo "$(date) : sauvegarde terminée"
