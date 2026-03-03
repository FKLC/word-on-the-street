PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS text_detections (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    image_id TEXT NOT NULL,
    image_path TEXT NOT NULL,
    latitude REAL,
    longitude REAL,
    captured_at TEXT,
    text TEXT NOT NULL,
    confidence REAL NOT NULL,
    bbox_x REAL NOT NULL,
    bbox_y REAL NOT NULL,
    bbox_width REAL NOT NULL,
    bbox_height REAL NOT NULL,
    bbox_px_x REAL NOT NULL,
    bbox_px_y REAL NOT NULL,
    bbox_px_width REAL NOT NULL,
    bbox_px_height REAL NOT NULL,
    created_at TEXT DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_text_detections_image_id ON text_detections(image_id);
CREATE INDEX IF NOT EXISTS idx_text_detections_text ON text_detections(text);
CREATE INDEX IF NOT EXISTS idx_text_detections_geo ON text_detections(latitude, longitude);

CREATE VIRTUAL TABLE IF NOT EXISTS text_fts USING fts5(
    text,
    content='text_detections',
    content_rowid='id',
    tokenize='unicode61 remove_diacritics 2'
);

CREATE TRIGGER IF NOT EXISTS text_detections_ai AFTER INSERT ON text_detections BEGIN
    INSERT INTO text_fts(rowid, text) VALUES (new.id, new.text);
END;

CREATE TRIGGER IF NOT EXISTS text_detections_ad AFTER DELETE ON text_detections BEGIN
    INSERT INTO text_fts(text_fts, rowid, text) VALUES ('delete', old.id, old.text);
END;

CREATE TRIGGER IF NOT EXISTS text_detections_au AFTER UPDATE ON text_detections BEGIN
    INSERT INTO text_fts(text_fts, rowid, text) VALUES ('delete', old.id, old.text);
    INSERT INTO text_fts(rowid, text) VALUES (new.id, new.text);
END;

INSERT INTO text_fts(text_fts) VALUES('rebuild');
