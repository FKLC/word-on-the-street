import csv
import json
import logging
import math
import os
import sys
from concurrent.futures import Future, ThreadPoolExecutor
from dataclasses import dataclass
from datetime import datetime
from functools import partial
from time import perf_counter
from typing import Dict, Iterator, List, Optional, Set, Tuple

import requests
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry


@dataclass(frozen=True)
class AppConfig:
    access_token: str = "MLY|..." # <-- REPLACE WITH YOUR MAPILLARY ACCESS TOKEN
    threads: int = 12
    tile_size: float = 0.01
    max_images_per_tile: int = 1000
    mapillary_images_url: str = "https://graph.mapillary.com/images"
    fetch_timeout_seconds: int = 30
    download_timeout_seconds: int = 15


@dataclass(frozen=True)
class JobConfig:
    key: str
    label: str
    lon_range: Tuple[float, float]
    lat_range: Tuple[float, float]


@dataclass(frozen=True)
class JobPaths:
    save_dir: str
    status_file: str
    log_file: str
    metadata_file: str


@dataclass
class RunStats:
    processed_tiles: int = 0
    tile_search_seconds_total: float = 0.0
    fetch_wait_seconds_total: float = 0.0
    image_download_seconds_total: float = 0.0
    images_written_total: int = 0
    prefetch_hits: int = 0
    prefetch_misses: int = 0


@dataclass(frozen=True)
class TileFetchResult:
    tile_id: str
    status_code: int
    fetch_elapsed: float
    latest_images: List[dict]


class JobRegistry:
    JOBS: Dict[str, JobConfig] = {
        "toronto_downtown": JobConfig(
            key="toronto_downtown",
            label="Toronto",
            lon_range=(-79.43, -79.35),
            lat_range=(43.62, 43.67),
        ),
    }

    @classmethod
    def selected_job(cls) -> JobConfig:
        requested_key = sys.argv[1] if len(sys.argv) > 1 else os.getenv("JOB_KEY")
        if not requested_key:
            available = ", ".join(sorted(cls.JOBS.keys()))
            raise ValueError(f"No job selected. Pass one as argv[1] or set JOB_KEY. Available jobs: {available}")
        if requested_key not in cls.JOBS:
            available = ", ".join(sorted(cls.JOBS.keys()))
            raise ValueError(f"Unknown job '{requested_key}'. Available jobs: {available}")
        return cls.JOBS[requested_key]


class PathManager:
    @staticmethod
    def for_job(job: JobConfig) -> JobPaths:
        workspace_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
        save_dir = os.path.join(workspace_root, "data", "raw", f"downloads_{job.key}")
        return JobPaths(
            save_dir=save_dir,
            status_file=os.path.join(workspace_root, "data", "status", f"status_{job.key}.json"),
            log_file=os.path.join(workspace_root, "logs", f"{job.key}.log"),
            metadata_file=os.path.join(save_dir, "metadata.csv"),
        )


class StatusStore:
    def __init__(self, status_file: str):
        self.status_file = status_file

    def load(self) -> dict:
        if os.path.exists(self.status_file):
            with open(self.status_file, "r") as file:
                return json.load(file)
        return {"completed_tiles": [], "seen_spots": {}}

    def save(self, status: dict) -> None:
        with open(self.status_file, "w") as file:
            json.dump(status, file)


class MapillaryClient:
    def __init__(self, config: AppConfig):
        self.config = config
        self.session = self._create_session()

    def _create_session(self) -> requests.Session:
        session = requests.Session()
        retries = Retry(total=3, backoff_factor=1, status_forcelist=[429, 500, 502, 503, 504])
        pool_connections = max(self.config.threads, 20)
        pool_maxsize = max(self.config.threads * 4, 40)
        adapter = HTTPAdapter(
            max_retries=retries,
            pool_connections=pool_connections,
            pool_maxsize=pool_maxsize,
            pool_block=True,
        )
        session.mount("https://", adapter)
        session.mount("http://", adapter)
        return session

    def fetch_tile_images(self, bbox: List[float]) -> Tuple[int, List[dict]]:
        params = {
            "access_token": self.config.access_token,
            "fields": "id,thumb_2048_url,captured_at,geometry",
            "bbox": ",".join(map(str, bbox)),
            "limit": self.config.max_images_per_tile,
        }
        response = self.session.get(
            self.config.mapillary_images_url,
            params=params,
            timeout=self.config.fetch_timeout_seconds,
        )
        data = response.json().get("data", []) if response.status_code == 200 else []
        return response.status_code, data

    @staticmethod
    def pick_latest_per_spot(images: List[dict]) -> List[dict]:
        latest_by_spot = {}
        for image in images:
            coords = image.get("geometry", {}).get("coordinates", [0, 0])
            spot_key = f"{round(coords[1], 5)}_{round(coords[0], 5)}"
            if spot_key not in latest_by_spot or image["captured_at"] > latest_by_spot[spot_key]["captured_at"]:
                latest_by_spot[spot_key] = image
        return list(latest_by_spot.values())

    def download_image(self, save_dir: str, image: dict) -> Optional[list]:
        image_id = image["id"]
        image_url = image.get("thumb_2048_url")
        captured_ms = image.get("captured_at")
        coords = image.get("geometry", {}).get("coordinates", [0, 0])
        destination_path = os.path.join(save_dir, f"{image_id}.jpg")

        if os.path.exists(destination_path) or not image_url:
            return None

        try:
            response = self.session.get(image_url, timeout=self.config.download_timeout_seconds)
            if response.status_code != 200:
                return None

            with open(destination_path, "wb") as file:
                file.write(response.content)

            captured_at = datetime.fromtimestamp(captured_ms / 1000).isoformat()
            return [image_id, coords[1], coords[0], captured_at]
        except Exception as error:
            logging.error(f"Error on {image_id}: {error}")
            return None


class TilePlanner:
    def __init__(self, job: JobConfig, tile_size: float):
        self.job = job
        self.tile_size = tile_size

    def tile_steps(self) -> Tuple[int, int]:
        min_lon, max_lon = self.job.lon_range
        min_lat, max_lat = self.job.lat_range
        lon_steps = math.ceil((max_lon - min_lon) / self.tile_size)
        lat_steps = math.ceil((max_lat - min_lat) / self.tile_size)
        return lon_steps, lat_steps

    def tile_bbox(self, i: int, j: int) -> List[float]:
        min_lon, _ = self.job.lon_range
        min_lat, _ = self.job.lat_range
        return [
            round(min_lon + (i * self.tile_size), 4),
            round(min_lat + (j * self.tile_size), 4),
            round(min_lon + ((i + 1) * self.tile_size), 4),
            round(min_lat + ((j + 1) * self.tile_size), 4),
        ]

    def pending_tiles(self, completed_tiles: Set[str]) -> Iterator[Tuple[str, List[float]]]:
        lon_steps, lat_steps = self.tile_steps()
        for i in range(lon_steps):
            for j in range(lat_steps):
                tile_id = f"{i}_{j}"
                if tile_id in completed_tiles:
                    logging.info(f"Skipping Tile {tile_id} (Already Done)")
                    continue
                yield tile_id, self.tile_bbox(i, j)


class MetadataStore:
    HEADER = ["image_id", "latitude", "longitude", "captured_at"]

    def __init__(self, metadata_file: str):
        self.metadata_file = metadata_file

    def append_rows(self, rows: List[list]) -> None:
        file_exists = os.path.isfile(self.metadata_file)
        with open(self.metadata_file, "a", newline="") as metadata_file:
            writer = csv.writer(metadata_file)
            if not file_exists:
                writer.writerow(self.HEADER)
            if rows:
                writer.writerows(rows)
                metadata_file.flush()


class JobRunner:
    def __init__(self, config: AppConfig, job: JobConfig):
        self.config = config
        self.job = job
        self.paths = PathManager.for_job(job)
        self.client = MapillaryClient(config)
        self.planner = TilePlanner(job, config.tile_size)
        self.status_store = StatusStore(self.paths.status_file)
        self.metadata_store = MetadataStore(self.paths.metadata_file)

    def ensure_output_dir(self) -> None:
        os.makedirs(self.paths.save_dir, exist_ok=True)

    def _fetch_tile_payload(self, tile_id: str, bbox: List[float]) -> TileFetchResult:
        logging.info(f"Processing Tile {tile_id} | BBox: {bbox}")
        fetch_started = perf_counter()
        status_code, tile_images = self.client.fetch_tile_images(bbox)
        fetch_elapsed = perf_counter() - fetch_started
        latest_images = self.client.pick_latest_per_spot(tile_images) if status_code == 200 else []
        return TileFetchResult(
            tile_id=tile_id,
            status_code=status_code,
            fetch_elapsed=fetch_elapsed,
            latest_images=latest_images,
        )

    @staticmethod
    def _submit_next_fetch(
        fetch_executor: ThreadPoolExecutor,
        pending_tiles: Iterator[Tuple[str, List[float]]],
        fetch_fn,
    ) -> Optional[Future]:
        next_tile = next(pending_tiles, None)
        return fetch_executor.submit(fetch_fn, *next_tile) if next_tile is not None else None

    def run(self) -> None:
        stats = RunStats()
        job_start = perf_counter()
        status = self.status_store.load()
        completed_tiles = set(status["completed_tiles"])
        pending_tiles = self.planner.pending_tiles(completed_tiles)
        is_first_processed_tile = True

        with ThreadPoolExecutor(max_workers=self.config.threads) as download_executor, ThreadPoolExecutor(
            max_workers=1
        ) as fetch_executor:
            current_fetch_future = self._submit_next_fetch(fetch_executor, pending_tiles, self._fetch_tile_payload)

            while current_fetch_future is not None:
                try:
                    fetch_wait_started = perf_counter()
                    fetch_result = current_fetch_future.result()
                    fetch_wait_elapsed = perf_counter() - fetch_wait_started
                    stats.tile_search_seconds_total += fetch_result.fetch_elapsed
                    stats.fetch_wait_seconds_total += fetch_wait_elapsed

                    next_fetch_future = self._submit_next_fetch(fetch_executor, pending_tiles, self._fetch_tile_payload)

                    if fetch_result.status_code == 429:
                        logging.error("Rate limited! Saving and exiting. Try again in a few minutes.")
                        return

                    if fetch_result.status_code != 200:
                        logging.warning(
                            f"Tile {fetch_result.tile_id} API status={fetch_result.status_code} | "
                            f"search={fetch_result.fetch_elapsed:.2f}s"
                        )
                        current_fetch_future = next_fetch_future
                        continue

                    download_elapsed = 0.0
                    successes = []
                    if fetch_result.latest_images:
                        download_image = partial(self.client.download_image, self.paths.save_dir)
                        download_started = perf_counter()
                        results = list(download_executor.map(download_image, fetch_result.latest_images))
                        download_elapsed = perf_counter() - download_started
                        stats.image_download_seconds_total += download_elapsed
                        successes = [row for row in results if row]
                        self.metadata_store.append_rows(successes)

                    stats.images_written_total += len(successes)
                    stats.processed_tiles += 1

                    status["completed_tiles"].append(fetch_result.tile_id)
                    completed_tiles.add(fetch_result.tile_id)
                    self.status_store.save(status)

                    prefetch_status = "n/a"
                    if not is_first_processed_tile:
                        if fetch_wait_elapsed <= 0.05:
                            prefetch_status = "hit"
                            stats.prefetch_hits += 1
                        else:
                            prefetch_status = "miss"
                            stats.prefetch_misses += 1
                    is_first_processed_tile = False

                    logging.info(
                        f"Tile {fetch_result.tile_id} finished | search={fetch_result.fetch_elapsed:.2f}s | "
                        f"download={download_elapsed:.2f}s | wait_for_fetch={fetch_wait_elapsed:.2f}s | "
                        f"prefetch={prefetch_status} | "
                        f"images={len(successes)}/{len(fetch_result.latest_images)}"
                    )
                    current_fetch_future = next_fetch_future
                except Exception as error:
                    logging.error(f"Tile pipeline failed: {error}. It will be retried next run.")
                    current_fetch_future = self._submit_next_fetch(
                        fetch_executor,
                        pending_tiles,
                        self._fetch_tile_payload,
                    )

        job_elapsed = perf_counter() - job_start
        dominant_phase = (
            "search"
            if stats.tile_search_seconds_total >= stats.image_download_seconds_total
            else "download"
        )
        logging.info(
            f"Job complete | tiles={stats.processed_tiles} | images={stats.images_written_total} | "
            f"search_total={stats.tile_search_seconds_total:.2f}s | "
            f"wait_for_fetch_total={stats.fetch_wait_seconds_total:.2f}s | "
            f"download_total={stats.image_download_seconds_total:.2f}s | "
            f"prefetch_hits={stats.prefetch_hits} | prefetch_misses={stats.prefetch_misses} | "
            f"total_runtime={job_elapsed:.2f}s | slower_phase={dominant_phase}"
        )


def configure_logging(log_file: str) -> None:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(message)s",
        handlers=[logging.FileHandler(log_file), logging.StreamHandler()],
    )


def main() -> None:
    config = AppConfig()
    job = JobRegistry.selected_job()
    paths = PathManager.for_job(job)
    os.makedirs(os.path.dirname(paths.log_file), exist_ok=True)
    os.makedirs(os.path.dirname(paths.status_file), exist_ok=True)
    configure_logging(paths.log_file)
    runner = JobRunner(config, job)
    runner.ensure_output_dir()
    logging.info(f"Starting job '{job.key}' ({job.label})")
    try:
        runner.run()
    except KeyboardInterrupt:
        logging.info("Manual stop detected. Job state is safe.")


if __name__ == "__main__":
    main()