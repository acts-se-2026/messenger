#!/usr/bin/env bash
set -euo pipefail

DB_PATH="../data/messagingapp.db"

echo "Stopping containers..."
docker compose down


echo "This will delete $DB_PATH and reset the database. Ctrl+C to abort."
sleep 5

echo "Removing SQLite database file..."
rm -rf "$DB_PATH"


echo "Starting containers..."
docker compose up -d