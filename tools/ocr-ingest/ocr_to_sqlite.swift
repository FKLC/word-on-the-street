import Foundation
import Vision
import SQLite3
import ImageIO

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

struct GeoRecord {
    let latitude: Double
    let longitude: Double
    let capturedAt: String
}

struct Detection {
    let imageId: String
    let imagePath: String
    let latitude: Double?
    let longitude: Double?
    let capturedAt: String?
    let text: String
    let confidence: Double
    let bboxX: Double
    let bboxY: Double
    let bboxWidth: Double
    let bboxHeight: Double
    let bboxPxX: Double
    let bboxPxY: Double
    let bboxPxWidth: Double
    let bboxPxHeight: Double
}

final class SQLiteStore {
    private var db: OpaquePointer?
    private var insertStmt: OpaquePointer?

    init(databasePath: String) throws {
        if sqlite3_open(databasePath, &db) != SQLITE_OK {
            let message = String(cString: sqlite3_errmsg(db))
            throw NSError(domain: "SQLite", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        try createSchema()
        try prepareInsertStatement()
    }

    deinit {
        if insertStmt != nil {
            sqlite3_finalize(insertStmt)
        }
        if db != nil {
            sqlite3_close(db)
        }
    }

    private func createSchema() throws {
        let sql = """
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
        """

        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
            let message = String(cString: sqlite3_errmsg(db))
            throw NSError(domain: "SQLite", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    private func prepareInsertStatement() throws {
        let insertSQL = """
        INSERT INTO text_detections (
            image_id, image_path, latitude, longitude, captured_at, text, confidence,
            bbox_x, bbox_y, bbox_width, bbox_height,
            bbox_px_x, bbox_px_y, bbox_px_width, bbox_px_height
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """

        if sqlite3_prepare_v2(db, insertSQL, -1, &insertStmt, nil) != SQLITE_OK {
            let message = String(cString: sqlite3_errmsg(db))
            throw NSError(domain: "SQLite", code: 3, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    func beginTransaction() {
        _ = sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)
    }

    func commitTransaction() {
        _ = sqlite3_exec(db, "COMMIT;", nil, nil, nil)
    }

    func insert(_ detection: Detection) throws {
        guard let stmt = insertStmt else {
            throw NSError(domain: "SQLite", code: 4, userInfo: [NSLocalizedDescriptionKey: "Insert statement not prepared"]) 
        }

        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)

        sqlite3_bind_text(stmt, 1, detection.imageId, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(stmt, 2, detection.imagePath, -1, SQLITE_TRANSIENT)

        if let latitude = detection.latitude {
            sqlite3_bind_double(stmt, 3, latitude)
        } else {
            sqlite3_bind_null(stmt, 3)
        }

        if let longitude = detection.longitude {
            sqlite3_bind_double(stmt, 4, longitude)
        } else {
            sqlite3_bind_null(stmt, 4)
        }

        if let capturedAt = detection.capturedAt {
            sqlite3_bind_text(stmt, 5, capturedAt, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(stmt, 5)
        }

        sqlite3_bind_text(stmt, 6, detection.text, -1, SQLITE_TRANSIENT)
        sqlite3_bind_double(stmt, 7, detection.confidence)
        sqlite3_bind_double(stmt, 8, detection.bboxX)
        sqlite3_bind_double(stmt, 9, detection.bboxY)
        sqlite3_bind_double(stmt, 10, detection.bboxWidth)
        sqlite3_bind_double(stmt, 11, detection.bboxHeight)
        sqlite3_bind_double(stmt, 12, detection.bboxPxX)
        sqlite3_bind_double(stmt, 13, detection.bboxPxY)
        sqlite3_bind_double(stmt, 14, detection.bboxPxWidth)
        sqlite3_bind_double(stmt, 15, detection.bboxPxHeight)

        if sqlite3_step(stmt) != SQLITE_DONE {
            let message = String(cString: sqlite3_errmsg(db))
            throw NSError(domain: "SQLite", code: 5, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}

final class OCRPipeline {
    private let folderPath: String
    private let metadataPath: String
    private let dbPath: String

    init(folderPath: String, metadataPath: String, dbPath: String) {
        self.folderPath = folderPath
        self.metadataPath = metadataPath
        self.dbPath = dbPath
    }

    func run() throws {
        let metadata = loadMetadata(from: metadataPath)
        let imagePaths = findImageFiles(in: folderPath)

        print("Found \(imagePaths.count) image files")
        print("Loaded \(metadata.count) metadata records")
        print("Writing OCR detections to \(dbPath)")

        let store = try SQLiteStore(databasePath: dbPath)
        store.beginTransaction()

        var processed = 0
        var insertedDetections = 0

        for imagePath in imagePaths {
            processed += 1
            let imageId = imageIdFromPath(imagePath)
            let geo = metadata[imageId]

            do {
                let detections = try detectText(imagePath: imagePath, imageId: imageId, geo: geo)
                for detection in detections {
                    try store.insert(detection)
                    insertedDetections += 1
                }
            } catch {
                print("[WARN] OCR failed for \(imagePath): \(error.localizedDescription)")
            }

            if processed % 100 == 0 {
                print("Processed \(processed)/\(imagePaths.count), inserted \(insertedDetections) detections")
            }
        }

        store.commitTransaction()
        print("Done. Processed \(processed) images, inserted \(insertedDetections) detections")
    }

    private func loadMetadata(from path: String) -> [String: GeoRecord] {
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else {
            print("[WARN] metadata.csv not found at \(path). Coordinates will be NULL.")
            return [:]
        }

        var map: [String: GeoRecord] = [:]
        let lines = raw.split(whereSeparator: { $0.isNewline })
        for (index, line) in lines.enumerated() {
            if index == 0 {
                continue
            }
            let parts = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if parts.count < 4 {
                continue
            }
            let imageId = parts[0]
            guard let lat = Double(parts[1]), let lon = Double(parts[2]) else {
                continue
            }
            map[imageId] = GeoRecord(latitude: lat, longitude: lon, capturedAt: parts[3])
        }
        return map
    }

    private func findImageFiles(in folder: String) -> [String] {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(atPath: folder) else {
            return []
        }

        var paths: [String] = []
        while let item = enumerator.nextObject() as? String {
            let lower = item.lowercased()
            if lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".png") {
                paths.append((folder as NSString).appendingPathComponent(item))
            }
        }
        return paths.sorted()
    }

    private func imageIdFromPath(_ path: String) -> String {
        return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    private func detectText(imagePath: String, imageId: String, geo: GeoRecord?) throws -> [Detection] {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: imagePath) as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw NSError(domain: "OCR", code: 10, userInfo: [NSLocalizedDescriptionKey: "Cannot decode image"])
        }

        let width = Double(cgImage.width)
        let height = Double(cgImage.height)

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        guard let observations = request.results else {
            return []
        }

        var detections: [Detection] = []
        detections.reserveCapacity(observations.count)

        for observation in observations {
            guard let top = observation.topCandidates(1).first else {
                continue
            }

            let bbox = observation.boundingBox
            let pxX = bbox.origin.x * width
            let pxY = bbox.origin.y * height
            let pxWidth = bbox.size.width * width
            let pxHeight = bbox.size.height * height

            detections.append(
                Detection(
                    imageId: imageId,
                    imagePath: imagePath,
                    latitude: geo?.latitude,
                    longitude: geo?.longitude,
                    capturedAt: geo?.capturedAt,
                    text: top.string,
                    confidence: Double(top.confidence),
                    bboxX: bbox.origin.x,
                    bboxY: bbox.origin.y,
                    bboxWidth: bbox.size.width,
                    bboxHeight: bbox.size.height,
                    bboxPxX: pxX,
                    bboxPxY: pxY,
                    bboxPxWidth: pxWidth,
                    bboxPxHeight: pxHeight
                )
            )
        }

        return detections
    }
}

let defaultFolder = "downloads_toronto_downtown"
let folderPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : defaultFolder
let metadataPath = CommandLine.arguments.count > 2
    ? CommandLine.arguments[2]
    : (folderPath as NSString).appendingPathComponent("metadata.csv")
let dbPath = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : "toronto_texts.sqlite"

do {
    let pipeline = OCRPipeline(folderPath: folderPath, metadataPath: metadataPath, dbPath: dbPath)
    try pipeline.run()
} catch {
    fputs("[ERROR] \(error.localizedDescription)\n", stderr)
    exit(1)
}
