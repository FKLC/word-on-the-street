#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_SQLITE="${1:-$ROOT_DIR/../../data/db/toronto_texts.sqlite}"
DB_NAME="${2:-toronto-texts}"
TMP_DIR="$ROOT_DIR/.tmp"
DUMP_SQL="$TMP_DIR/text_detections_inserts.sql"

if [[ ! -f "$SOURCE_SQLITE" ]]; then
  echo "[ERROR] Source SQLite not found: $SOURCE_SQLITE"
  exit 1
fi

mkdir -p "$TMP_DIR"

cd "$ROOT_DIR"

echo "[1/5] Applying schema to local D1 ($DB_NAME)..."
npx wrangler d1 execute "$DB_NAME" --local --file=db/schema.sql

echo "[2/5] Clearing existing rows..."
npx wrangler d1 execute "$DB_NAME" --local --command="DELETE FROM text_detections;"

echo "[3/5] Exporting text_detections inserts from source SQLite..."
sqlite3 "$SOURCE_SQLITE" ".mode insert text_detections" "SELECT * FROM text_detections;" > "$DUMP_SQL"

echo "[4/5] Importing rows into local D1..."
npx wrangler d1 execute "$DB_NAME" --local --file="$DUMP_SQL"

echo "[5/5] Rebuilding FTS index..."
npx wrangler d1 execute "$DB_NAME" --local --command="INSERT INTO text_fts(text_fts) VALUES('rebuild');"

echo "[DONE] Local D1 bootstrap complete."
