-- Example SQLite queries for toronto_texts.sqlite
-- Usage:
--   sqlite3 -header -column toronto_texts.sqlite < example_queries.sql
-- Or run individual queries by copying them.

-- 1) One representative image per most-seen text (top 20 texts)
WITH top_texts AS (
    SELECT LOWER(text) AS normalized_text, COUNT(*) AS n
    FROM text_detections
    GROUP BY LOWER(text)
    ORDER BY n DESC
    LIMIT 20
),
ranked AS (
    SELECT
        LOWER(td.text) AS normalized_text,
        td.text,
        td.image_id,
        td.image_path,
        td.confidence,
        tt.n,
        ROW_NUMBER() OVER (
            PARTITION BY LOWER(td.text)
            ORDER BY td.confidence DESC, td.image_id
        ) AS rn
    FROM text_detections td
    JOIN top_texts tt ON LOWER(td.text) = tt.normalized_text
)
SELECT
    normalized_text,
    n AS occurrences,
    image_id,
    image_path,
    ROUND(confidence, 3) AS confidence,
    text AS sample_text
FROM ranked
WHERE rn = 1
ORDER BY occurrences DESC;

-- 2) All text found in one image
-- Replace image path as needed.
SELECT
    text,
    ROUND(confidence, 3) AS confidence,
    ROUND(bbox_x, 4) AS x,
    ROUND(bbox_y, 4) AS y,
    ROUND(bbox_width, 4) AS w,
    ROUND(bbox_height, 4) AS h
FROM text_detections
WHERE image_path = 'downloads_toronto_downtown/1019438481925303.jpg'
ORDER BY confidence DESC, text;

-- 3) Search for a string (case-insensitive)
-- Replace 'stop' with your target text.
SELECT
    image_id,
    image_path,
    text,
    ROUND(confidence, 3) AS confidence,
    ROUND(latitude, 6) AS latitude,
    ROUND(longitude, 6) AS longitude
FROM text_detections
WHERE LOWER(text) LIKE '%stop%'
ORDER BY confidence DESC, image_id
LIMIT 200;
