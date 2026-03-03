const form = document.getElementById("search-form");
const qInput = document.getElementById("q");
const meta = document.getElementById("meta");
const results = document.getElementById("results");
const empty = document.getElementById("empty");
const prev = document.getElementById("prev");
const next = document.getElementById("next");
const MAPILLARY_APP_URL = "https://www.mapillary.com/app";

let currentQuery = "";
let currentOffset = 0;
const limit = 30;
let currentTotal = 0;

function isValidQuery(query) {
  if (query.length < 2) return false;
  return /[A-Za-z0-9]/.test(query);
}

function esc(value) {
  return String(value)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

function renderItems(items) {
  results.innerHTML = items
    .map((item) => {
      const mapillaryViewerUrl = MAPILLARY_APP_URL + '/?pKey=' + encodeURIComponent(item.imageId) + '&focus=photo';
      const qParam = encodeURIComponent(currentQuery);
      const oParam = encodeURIComponent(currentOffset);
      const locationHtml = (item.lat != null && item.lon != null)
        ? '<a href="https://www.openstreetmap.org/?mlat=' + item.lat + '&mlon=' + item.lon + '&zoom=17" target="_blank" rel="noreferrer">View on map</a>'
        : '-';
      return '<article class="card">'
        + '<div class="text" title="' + esc(item.text) + '">' + esc(item.text) + '</div>'
        + '<div class="row"><span>Result</span><span>#' + item.id + '</span></div>'
        + '<div class="row"><span>Location</span><span>' + locationHtml + '</span></div>'
        + '<div class="actions">'
        + '<a class="link" href="/view?id=' + item.id + '&q=' + qParam + '&offset=' + oParam + '">View highlighted text</a>'
        + '<a class="link" href="' + esc(mapillaryViewerUrl) + '" target="_blank" rel="noreferrer">Open full photo</a>'
        + '</div>'
        + '</article>'
    })
    .join("");
}

async function runSearch(query, offset = 0, updateHistory = true) {
  currentQuery = query;
  currentOffset = offset;
  empty.textContent = "";
  results.innerHTML = "";
  meta.textContent = "Searching...";

  if (updateHistory) {
    const url = new URL(window.location.href);
    url.searchParams.set("q", query);
    url.searchParams.set("offset", String(offset));
    history.replaceState({}, "", url);
  }

  const res = await fetch('/api/search?q=' + encodeURIComponent(query) + '&limit=' + limit + '&offset=' + offset);
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    meta.textContent = data.error || "Something went wrong while searching.";
    empty.textContent = "Try a normal word or phrase (example: stop, coffee, queen).";
    return;
  }

  currentTotal = data.total;

  meta.textContent = data.total.toLocaleString() + ' results for "' + query + '" • showing ' + data.results.length + ' on this page';
  prev.disabled = data.offset <= 0;
  next.disabled = data.offset + data.limit >= data.total;

  if (!data.results.length) {
    empty.textContent = "No matches found for that search.";
    return;
  }
  renderItems(data.results);
}

form.addEventListener("submit", (e) => {
  e.preventDefault();
  const q = qInput.value.trim();
  if (!q) return;
  if (!isValidQuery(q)) {
    meta.textContent = "Please enter at least 2 characters and include a letter or number.";
    empty.textContent = "";
    results.innerHTML = "";
    return;
  }
  runSearch(q, 0);
});

prev.addEventListener("click", () => {
  const nextOffset = Math.max(currentOffset - limit, 0);
  runSearch(currentQuery, nextOffset);
});

next.addEventListener("click", () => {
  const nextOffset = currentOffset + limit;
  if (nextOffset < currentTotal) {
    runSearch(currentQuery, nextOffset);
  }
});

const initialParams = new URLSearchParams(window.location.search);
const initialQuery = (initialParams.get("q") || "").trim();
const initialOffset = Number(initialParams.get("offset") || "0");

if (initialQuery) {
  qInput.value = initialQuery;
  runSearch(initialQuery, Number.isFinite(initialOffset) ? Math.max(0, Math.trunc(initialOffset)) : 0, false);
}
