#!/bin/sh
//usr/bin/true; SRC="$(cd "$(dirname "$0")/.." && pwd)"
//usr/bin/true; WORK="${OVERHEAD_CACHE_DIR:-${TMPDIR:-/tmp}/overhead-scripts}/make-catalog"; mkdir -p "$WORK"
//usr/bin/true; KEY="$( (swiftc --version 2>&1; shasum -a 256 "$SRC/Scripts/JSONFormat.swift" "$0" | awk '{print $1}') | shasum -a 256 | awk '{print $1}' )"
//usr/bin/true; BIN="$WORK/make-catalog-$KEY"
//usr/bin/true; if [ ! -x "$BIN" ]; then BUILD="$WORK/build.$$"; mkdir -p "$BUILD"; cp "$0" "$BUILD/main.swift"; swiftc -O -o "$BUILD/bin" "$SRC/Scripts/JSONFormat.swift" "$BUILD/main.swift" || { rm -rf "$BUILD"; exit 1; }; rm -f "$WORK"/make-catalog-*; mv "$BUILD/bin" "$BIN"; rm -rf "$BUILD"; fi
//usr/bin/true; exec "$BIN" "${1:-$SRC}"
import Foundation
import CryptoKit

// Builds catalog.json from the line data.
//
// The catalog is everything the app needs to *talk about* a line it hasn't
// downloaded: identity, colour, badge, stations for search, and the hash/size
// used to decide whether an installed copy is stale.

let schemaVersion = 3

let root = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : FileManager.default.currentDirectoryPath
let fm = FileManager.default

func die(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func path(_ parts: String...) -> String {
    parts.reduce(root) { ($0 as NSString).appendingPathComponent($1) }
}

func read(_ file: String) -> Data {
    guard let data = fm.contents(atPath: file) else { die("missing \(file)") }
    return data
}

func json(_ file: String) -> JSONFormat.Value {
    guard let value = try? JSONFormat.read(read(file)) else { die("unreadable \(file)") }
    return value
}

// MARK: - Value access

extension JSONFormat.Value {
    subscript(key: String) -> JSONFormat.Value? {
        guard case .object(let pairs) = self else { return nil }
        return pairs.first { $0.0 == key }?.1
    }
    var items: [JSONFormat.Value] {
        guard case .array(let a) = self else { return [] }
        return a
    }
    var text: String {
        guard case .string(let s) = self else { return "" }
        return s
    }
    var flag: Bool {
        guard case .bool(let b) = self else { return false }
        return b
    }
}

func obj(_ pairs: [(String, JSONFormat.Value)]) -> JSONFormat.Value {
    .object(pairs.sorted { $0.0 < $1.0 })
}

// MARK: - Inputs

let version = String(decoding: read(path("VERSION")), as: UTF8.self)
    .trimmingCharacters(in: .whitespacesAndNewlines)

func listing(_ directory: String, extension ext: String) -> [String] {
    let dir = path(directory)
    guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
    return names
        .filter { ($0 as NSString).pathExtension == ext }
        .map { ($0 as NSString).deletingPathExtension }
        .sorted()
}

func section(_ file: String, _ key: String) -> [JSONFormat.Value] {
    let full = path(file)
    guard fm.fileExists(atPath: full) else { return [] }
    return json(full)[key]?.items ?? []
}

let segments = section("Segments.json", "segments")
let operators = section("Operators.json", "operators")

// MARK: - Lines

func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

let folders = ((try? fm.contentsOfDirectory(atPath: path("Lines"))) ?? [])
    .filter { !$0.hasPrefix(".") }
    .sorted()

enum FolderResult {
    case ok(line: JSONFormat.Value, stations: [JSONFormat.Value])
    case error(String)
}

var results = [FolderResult?](repeating: nil, count: folders.count)
results.withUnsafeMutableBufferPointer { buf in
    DispatchQueue.concurrentPerform(iterations: folders.count) { i in
        let folder = folders[i]
        let linePath = path("Lines", folder, "Line.json")
        let badgePath = path("Lines", folder, "Badge.json")
        guard let lineRaw = try? Data(contentsOf: URL(fileURLWithPath: linePath)) else {
            buf[i] = .error("missing \(linePath)"); return
        }
        guard let badgeRaw = try? Data(contentsOf: URL(fileURLWithPath: badgePath)) else {
            buf[i] = .error("missing \(badgePath)"); return
        }
        guard let parsed = try? JSONFormat.read(lineRaw) else {
            buf[i] = .error("\(folder): unreadable Line.json"); return
        }
        let entries = parsed.items
        guard entries.count == 1 else {
            buf[i] = .error("\(folder): expected one line per folder, found \(entries.count)"); return
        }
        let line = entries[0]
        guard let id = line["id"]?.text else {
            buf[i] = .error("\(folder): missing line id"); return
        }
        guard let badgeParsed = try? JSONFormat.read(badgeRaw) else {
            buf[i] = .error("unreadable \(badgePath)"); return
        }
        let badge = badgeParsed["lines"]?[id]

        let lineStations = line["stations"]?.items ?? []
        var folderStations: [JSONFormat.Value] = []
        folderStations.reserveCapacity(lineStations.count)
        for (index, station) in lineStations.enumerated() {
            folderStations.append(obj([
                ("id", station["id"] ?? .string("")),
                ("lineId", .string(id)),
                ("index", .int(index)),
                ("name", station["name"] ?? .object([])),
                ("code", station["stationCode"] ?? .string("")),
                ("lat", station["latitude"] ?? .null),
                ("lon", station["longitude"] ?? .null),
            ]))
        }

        let connects = Set((line["throughServices"]?.items ?? []).compactMap { service -> String? in
            let value = service["connectingLineId"]?.text ?? ""
            return value.isEmpty ? nil : value
        }).sorted()

        var entry: [(String, JSONFormat.Value)] = [
            ("id", .string(id)),
            ("folder", .string(folder)),
            ("name", line["name"] ?? .object([])),
            ("operatorId", line["operatorId"] ?? .string("")),
            ("colorHex", line["colorHex"] ?? .string("")),
            ("isLoop", .bool(line["isLoop"]?.flag ?? false)),
            ("symbol", badge?["symbol"] ?? .string("")),
            ("badgeStyle", badge?["style"] ?? .string("jr")),
            ("stationCount", .int(lineStations.count)),
            ("bytes", .int(lineRaw.count + badgeRaw.count)),
            ("sha256", .string(digest(lineRaw))),
            ("badgeSha256", .string(digest(badgeRaw))),
            ("connects", .array(connects.map { .string($0) })),
        ]
        if let segment = line["segment"]?.text, !segment.isEmpty {
            entry.append(("segment", .string(segment)))
        }
        buf[i] = .ok(line: obj(entry), stations: folderStations)
    }
}

var lines: [JSONFormat.Value] = []
var stations: [JSONFormat.Value] = []
lines.reserveCapacity(folders.count)
for result in results {
    switch result! {
    case .ok(let line, let folderStations):
        lines.append(line)
        stations.append(contentsOf: folderStations)
    case .error(let message):
        die(message)
    }
}

// MARK: - Checks

let knownSegments = Set(segments.map { $0["id"]?.text ?? "" })
let knownOperators = Set(operators.map { $0["id"]?.text ?? "" })
for line in lines {
    let folder = line["folder"]?.text ?? "?"
    if let segment = line["segment"]?.text, !segment.isEmpty,
       !knownSegments.contains(segment) {
        die("\(folder): unknown segment \(segment)")
    }
    let operatorId = line["operatorId"]?.text ?? ""
    if !knownOperators.isEmpty, !knownOperators.contains(operatorId) {
        die("\(folder): unknown operator \(operatorId)")
    }
}

// MARK: - Output

let styles = listing("BadgeStyles", extension: "json")
// Curated operator marks, for the operators whose sites have no usable
// favicon. Named by operator id with ":" swapped for "_".
let operatorIcons = listing("OperatorIcons", extension: "png")

let catalog = obj([
    ("schemaVersion", .int(schemaVersion)),
    ("version", .string(version)),
    ("styles", .array(styles.map { .string($0) })),
    ("operatorIcons", .array(operatorIcons.map { .string($0) })),
    ("segments", .array(segments)),
    ("operators", .array(operators)),
    ("ridership", json(path("Ridership.json"))),
    ("lines", .array(lines)),
    ("stations", .array(stations)),
])

let out = path("catalog.json")
try! (JSONFormat.compact(catalog) + "\n").write(toFile: out, atomically: true, encoding: .utf8)

let lineIds = Set(lines.map { $0["id"]?.text ?? "" })
let dangling = Set(lines.flatMap { ($0["connects"]?.items ?? []).map(\.text) })
    .subtracting(lineIds)
let size = ((try? fm.attributesOfItem(atPath: out))?[.size] as? Int) ?? 0
let payload = lines.reduce(0) { total, line -> Int in
    guard case .int(let bytes)? = line["bytes"] else { return total }
    return total + bytes
}

print(String(format: "catalog.json  %.0f KB  version %@", Double(size) / 1024, version))
print("  lines \(lines.count)  stations \(stations.count)"
      + "  styles \(styles.count)  operator icons \(operatorIcons.count)")
print(String(format: "  payload total %.1f MB", Double(payload) / 1_048_576))
if !dangling.isEmpty {
    print("  WARNING dangling connectingLineId: \(dangling.sorted())")
}
