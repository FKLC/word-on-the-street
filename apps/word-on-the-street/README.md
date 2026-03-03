# Word on the Street

Word on the Street is a Cloudflare Worker + D1 app for searching OCR text extracted from Mapillary imagery.

It provides:
- Full-text search (FTS5) over OCR detections
- A detection detail page for each search result

## Project structure

```text
apps/word-on-the-street/
├── app/                 # Worker source
│   └── worker.ts
├── web/                 # Static frontend assets
│   ├── index.html
│   ├── view.html
│   └── js/
│       ├── index.js
│       └── view.js
├── db/
│   └── schema.sql       # D1 schema + FTS setup
├── scripts/
│   └── bootstrap-local.sh
├── wrangler.toml
├── package.json
└── README.md
```

## Quick start (local)

1) Install dependencies

```bash
cd apps/word-on-the-street
npm install
```

2) Create D1 database (first time)

```bash
npx wrangler d1 create toronto-texts
```

Copy the returned `database_id` into `wrangler.toml`.

3) Bootstrap local D1 from a source SQLite

```bash
npm run bootstrap:local
```

Optionally pass custom source DB and D1 name:

```bash
bash scripts/bootstrap-local.sh /path/to/toronto_texts.sqlite toronto-texts
```

4) Run locally

```bash
npm run dev:local
```

Open `http://127.0.0.1:8787`.

## Deployment

```bash
npm run deploy
```

For remote D1 imports, use `wrangler d1 execute --remote` with `db/schema.sql`, then import your INSERT SQL and rebuild FTS.

## API

- `GET /api/health`
- `GET /api/search?q=stop&limit=30&offset=0`
- `GET /api/detection?id=72`

## Caching behavior

- `/api/search`: `max-age=60`
- `/api/detection`: `max-age=300`

## Open-source notes

- Do not commit secrets/tokens.
- Keep large generated dumps out of git.
- `node_modules/` and Wrangler local state are ignored via `.gitignore`.
