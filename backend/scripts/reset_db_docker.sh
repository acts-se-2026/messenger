#!/usr/bin/env bash
set -euo pipefail

DB_PATH="./Data/messagingapp.db"

echo "This will delete $DB_PATH and reset the database. Ctrl+C to abort."
sleep 5

echo "Stopping containers..."
docker compose down

echo "Removing SQLite database file..."
rm -fv "$DB_PATH" "${DB_PATH}-wal" "${DB_PATH}-shm"

echo "Starting containers..."
docker compose up -d