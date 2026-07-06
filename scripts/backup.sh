#!/usr/bin/env bash
# Creates a timestamped backup of the local hotelbooking-postgres database.
set -euo pipefail

CONTAINER_NAME="hotelbooking-postgres"
DB_NAME="bookings"
DB_USER="app_user"
BACKUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/backups"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
BACKUP_FILE="${BACKUP_DIR}/bookings_${TIMESTAMP}.dump"

mkdir -p "$BACKUP_DIR"

echo "Checking that the database container is running..."
if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
    echo "Error: container '${CONTAINER_NAME}' is not running. Start it with: docker compose -f db/docker-compose.yml up -d"
    exit 1
fi

echo "Creating backup: ${BACKUP_FILE}"
# Custom format (-Fc) so it's compressed and works with pg_restore for a
# clean restore into a fresh database, including parallel restore support.
docker exec -t "$CONTAINER_NAME" pg_dump -U "$DB_USER" -d "$DB_NAME" -Fc > "$BACKUP_FILE"

echo "Backup complete."
echo "File: ${BACKUP_FILE}"
echo "Size: $(du -h "$BACKUP_FILE" | cut -f1)"
