interface Env {
  DB: D1Database;
  ASSETS?: Fetcher;
}

type SearchRow = {
  id: number;
  image_id: string;
  text: string;
  latitude: number | null;
  longitude: number | null;
};

type DetectionRow = {
  id: number;
  image_id: string;
  text: string;
  latitude: number | null;
  longitude: number | null;
};

const PAGE_SIZE_DEFAULT = 30;
const PAGE_SIZE_MAX = 100;

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    if (url.pathname === "/api/health") {
      return json({ ok: true });
    }

    if (url.pathname === "/api/search") {
      return withEdgeCache(request, 60, () => handleSearch(url, env));
    }

    if (url.pathname === "/api/detection") {
      return withEdgeCache(request, 300, () => handleDetection(url, env));
    }

    if (url.pathname === "/favicon.ico") {
      return new Response(null, { status: 204 });
    }

    if (url.pathname === "/") {
      return serveAsset(env, new Request(new URL("/index.html", url.origin).toString(), request));
    }

    if (url.pathname === "/view") {
      return serveAsset(env, new Request(new URL("/view.html", url.origin).toString(), request));
    }

    return serveAsset(env, request);
  }
};

function serveAsset(env: Env, request: Request): Promise<Response> {
  if (!env.ASSETS || typeof env.ASSETS.fetch !== "function") {
    return Promise.resolve(new Response("Not Found", { status: 404 }));
  }
  return env.ASSETS.fetch(request);
}

async function handleDetection(url: URL, env: Env): Promise<Response> {
  const id = clampInt(url.searchParams.get("id"), 0, 1, Number.MAX_SAFE_INTEGER);
  if (!id) {
    return json({ error: "Missing id query param" }, 400);
  }

  const row = await env.DB.prepare(
    `SELECT id, image_id, text, latitude, longitude
     FROM text_detections
     WHERE id = ?1`
  )
    .bind(id)
    .first<DetectionRow>();

  if (!row) {
    return json({ error: "Not found" }, 404);
  }

  return json({
    id: row.id,
    imageId: row.image_id,
    text: row.text,
    lat: row.latitude,
    lon: row.longitude
  });
}

async function handleSearch(url: URL, env: Env): Promise<Response> {
  const q = (url.searchParams.get("q") || "").trim();
  const limit = clampInt(url.searchParams.get("limit"), PAGE_SIZE_DEFAULT, 1, PAGE_SIZE_MAX);
  const offset = clampInt(url.searchParams.get("offset"), 0, 0, 1_000_000);

  if (!q) {
    return json({ total: 0, limit, offset, results: [] });
  }

  const validationError = validateSearchQuery(q);
  if (validationError) {
    return json({ error: validationError }, 400);
  }

  // append * to each token for prefix search: "unde" matches "under", "underpass", etc.
  const ftsQuery = q.split(/\s+/).map(t => t + "*").join(" ");

  try {
    const countStmt = env.DB.prepare(
      `SELECT COUNT(*) AS total
       FROM text_fts
       WHERE text_fts MATCH ?1`
    ).bind(ftsQuery);

    const countRow = await countStmt.first<{ total: number }>();
    const total = countRow?.total ?? 0;

    const stmt = env.DB.prepare(
      `SELECT
         td.id,
         td.image_id,
         td.text,
         td.latitude,
         td.longitude
       FROM text_fts
       JOIN text_detections td ON td.id = text_fts.rowid
       WHERE text_fts MATCH ?1
       ORDER BY bm25(text_fts) ASC, td.confidence DESC
       LIMIT ?2 OFFSET ?3`
    ).bind(ftsQuery, limit, offset);

    const { results } = await stmt.all<SearchRow>();

    const mapped = (results || []).map((row) => ({
      id: row.id,
      imageId: row.image_id,
      text: row.text,
      lat: row.latitude,
      lon: row.longitude
    }));

    return json({ total, limit, offset, results: mapped });
  } catch {
    return json({ error: "Invalid search query. Use letters/numbers and optional spaces." }, 400);
  }
}

function validateSearchQuery(query: string): string | null {
  if (query.length < 2) {
    return "Query must be at least 2 characters.";
  }
  if (!/[A-Za-z0-9]/.test(query)) {
    return "Query must contain at least one letter or number.";
  }
  return null;
}

async function withEdgeCache(request: Request, ttlSeconds: number, build: () => Promise<Response>): Promise<Response> {
  if (request.method !== "GET") {
    return build();
  }

  const cache = await caches.open("api-cache-v1");
  const cacheKey = new Request(request.url, request);
  const cached = await cache.match(cacheKey);
  if (cached) {
    return cached;
  }

  const response = await build();
  if (!response.ok) {
    return response;
  }

  const cacheable = new Response(response.body, response);
  cacheable.headers.set("cache-control", `public, max-age=${ttlSeconds}`);
  await cache.put(cacheKey, cacheable.clone());
  return cacheable;
}

function clampInt(value: string | null, fallback: number, min: number, max: number): number {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.max(min, Math.min(max, Math.trunc(parsed)));
}

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store"
    }
  });
}
