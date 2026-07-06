#!/usr/bin/env bash
# Restores a backup produced by backup.sh into a FRESH database, so we
# never overwrite live data and can prove the backup actually works.
#
# Usage:
#   ./scripts/restore.sh [path/to/backup.dump] [target_db_name]
#
# If no backup file is given, the most recent one in ./backups is used.
# If no target db name is given, "bookings_restore_test" is used.
set -euo pipefail

CONTAINER_NAME="hotelbooking-postgres"
DB_USER="app_user"
BACKUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/backups"

BACKUP_FILE="${1:-}"
TARGET_DB="${2:-bookings_restore_test}"

if [ -z "$BACKUP_FILE" ]; then
    BACKUP_FILE=$(ls -t "${BACKUP_DIR}"/*.dump 2>/dev/null | head -n 1 || true)
    if [ -z "$BACKUP_FILE" ]; then
        echo "Error: no backup file given and none found in ${BACKUP_DIR}"
        exit 1
    fi
    echo "No backup file specified, using most recent: ${BACKUP_FILE}"
fi

if [ ! -f "$BACKUP_FILE" ]; then
    echo "Error: backup file not found: ${BACKUP_FILE}"
    exit 1
fi

if ! docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
    echo "Error: container '${CONTAINER_NAME}' is not running. Start it with: docker compose -f db/docker-compose.yml up -d"
    exit 1
fi

echo "Recreating fresh database '${TARGET_DB}' inside the container..."
docker exec -t "$CONTAINER_NAME" psql -U "$DB_USER" -d postgres -c "DROP DATABASE IF EXISTS ${TARGET_DB};"
docker exec -t "$CONTAINER_NAME" psql -U "$DB_USER" -d postgres -c "CREATE DATABASE ${TARGET_DB};"

echo "Restoring ${BACKUP_FILE} into ${TARGET_DB}..."
docker exec -i "$CONTAINER_NAME" pg_restore -U "$DB_USER" -d "$TARGET_DB" --no-owner < "$BACKUP_FILE"

echo "Restore complete. Verifying row counts..."
BOOKING_COUNT=$(docker exec -t "$CONTAINER_NAME" psql -U "$DB_USER" -d "$TARGET_DB" -t -c "SELECT COUNT(*) FROM hotel_bookings;" | tr -d '[:space:]')
EVENT_COUNT=$(docker exec -t "$CONTAINER_NAME" psql -U "$DB_USER" -d "$TARGET_DB" -t -c "SELECT COUNT(*) FROM booking_events;" | tr -d '[:space:]')

echo "hotel_bookings rows restored: ${BOOKING_COUNT}"
echo "booking_events rows restored: ${EVENT_COUNT}"

if [ "$BOOKING_COUNT" -gt 0 ]; then
    echo "Restore verified successfully: ${TARGET_DB} contains data."
else
    echo "Warning: restored database has 0 rows in hotel_bookings - check the backup file."
    exit 1
fi
