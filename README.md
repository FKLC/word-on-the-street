# Word on the Street Workspace

This repository is organized as a multi-project workspace for map imagery ingestion, OCR extraction, and searchable web delivery.

> Vibe coded completely. I don't even know if I can put my name into the LICENSE file.

## Layout

```text
├── LICENSE
├── README.md
├── apps/
│   └── word-on-the-street/        # Cloudflare Worker + D1 search app
├── pipelines/
│   └── mapillary-downloader/      # Python image/metadata downloader
├── tools/
│   └── ocr-ingest/                # Swift OCR -> SQLite ingester
├── data/
│   ├── db/                        # Local SQLite databases
│   ├── raw/                       # Downloaded imagery + metadata
│   └── status/                    # Pipeline status files
├── queries/                       # Example SQL queries
├── logs/                          # Runtime logs
└── .gitignore
```

## Main app (deployable)

`apps/word-on-the-street` is the deployable app.

### Local run

```bash
cd apps/word-on-the-street
npm install
npm run bootstrap:local
npm run dev:local
```

Default local URL: `http://127.0.0.1:8787`.

### Deploy

```bash
cd apps/word-on-the-street
npm run deploy
```

## Data pipeline components

### Downloader (Python)

```bash
python3 pipelines/mapillary-downloader/app.py toronto_downtown
```

### OCR ingest (Swift)

```bash
cd tools/ocr-ingest
swiftc ocr_to_sqlite.swift -o ocr_to_sqlite
./ocr_to_sqlite ../../data/raw/downloads_toronto_downtown ../../data/raw/downloads_toronto_downtown/metadata.csv ../../data/db/toronto_texts.sqlite
```
