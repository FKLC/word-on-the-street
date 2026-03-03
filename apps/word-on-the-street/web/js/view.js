const statusEl = document.getElementById("status");
const detailsEl = document.getElementById("details");
const textEl = document.getElementById("detected-text");
const imageIdEl = document.getElementById("img-id");
const mapLinkEl = document.getElementById("map-link");
const mapillaryLinkEl = document.getElementById("mapillary-link");
const backLinkEl = document.getElementById("back-link");

const params = new URLSearchParams(window.location.search);
const id = params.get("id");
const MAPILLARY_APP_URL = "https://www.mapillary.com/app";
const fromQuery = params.get("q");
const fromOffset = params.get("offset");

if (fromQuery && backLinkEl) {
  const backUrl = new URL("/", window.location.origin);
  backUrl.searchParams.set("q", fromQuery);
  if (fromOffset) backUrl.searchParams.set("offset", fromOffset);
  backLinkEl.href = backUrl.toString();
}

async function run() {
  if (!id) {
    statusEl.innerHTML = '<span class="error">This page needs a valid result link.</span>';
    return;
  }

  const detRes = await fetch("/api/detection?id=" + encodeURIComponent(id));

  if (!detRes.ok) {
    statusEl.innerHTML = '<span class="error">We could not find this result.</span>';
    return;
  }

  const data = await detRes.json();

  statusEl.textContent = "";
  detailsEl.style.display = "block";

  textEl.textContent = data.text;
  imageIdEl.textContent = data.imageId;

  if (data.lat != null && data.lon != null && mapLinkEl) {
    mapLinkEl.href = "https://www.openstreetmap.org/?mlat=" + data.lat + "&mlon=" + data.lon + "&zoom=17";
  } else if (mapLinkEl) {
    mapLinkEl.textContent = "-";
    mapLinkEl.removeAttribute("href");
  }

  mapillaryLinkEl.href = MAPILLARY_APP_URL + "/?pKey=" + encodeURIComponent(data.imageId) + "&focus=photo";

  document.getElementById("mly").src = "https://www.mapillary.com/embed?image_key=" + encodeURIComponent(data.imageId);
}

run().catch(() => {
  if (statusEl) statusEl.innerHTML = '<span class="error">Something went wrong loading this page.</span>';
});
