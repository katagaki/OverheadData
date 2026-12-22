#!/bin/sh
//usr/bin/true; SRC="$(cd "$(dirname "$0")/.." && pwd)"
//usr/bin/true; WORK="${OVERHEAD_CACHE_DIR:-${TMPDIR:-/tmp}/overhead-scripts}/format-data"; mkdir -p "$WORK"
//usr/bin/true; KEY="$( (swiftc --version 2>&1; shasum -a 256 "$SRC/Scripts/JSONFormat.swift" "$0" | awk '{print $1}') | shasum -a 256 | awk '{print $1}' )"
//usr/bin/true; BIN="$WORK/format-data-$KEY"
//usr/bin/true; if [ ! -x "$BIN" ]; then BUILD="$WORK/build.$$"; mkdir -p "$BUILD"; cp "$0" "$BUILD/main.swift"; swiftc -O -o "$BUILD/bin" "$SRC/Scripts/JSONFormat.swift" "$BUILD/main.swift" || { rm -rf "$BUILD"; exit 1; }; rm -f "$WORK"/format-data-*; mv "$BUILD/bin" "$BIN"; rm -rf "$BUILD"; fi
//usr/bin/true; exec "$BIN" "${1:-$SRC}"
import Foundation

// Rewrites the hand-authored data in the house style: keys sorted, 4-space
// indent, arrays of scalars on one line. Run it after editing by hand or by
// script, so a data diff shows what changed rather than how it was written.

let root = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : FileManager.default.currentDirectoryPath
let fm = FileManager.default

var targets: [String] = []
let linesRoot = (root as NSString).appendingPathComponent("Lines")
for folder in ((try? fm.contentsOfDirectory(atPath: linesRoot)) ?? []).sorted() {
    let dir = (linesRoot as NSString).appendingPathComponent(folder)
    for file in ["Line.json", "Badge.json"] {
        let path = (dir as NSString).appendingPathComponent(file)
        if fm.fileExists(atPath: path) { targets.append(path) }
    }
}
for file in ["Operators.json", "Segments.json"] {
    let path = (root as NSString).appendingPathComponent(file)
    if fm.fileExists(atPath: path) { targets.append(path) }
}

enum Outcome { case unchanged, rewritten, failed }
var outcomes = [Outcome](repeating: .unchanged, count: targets.count)
outcomes.withUnsafeMutableBufferPointer { buf in
    DispatchQueue.concurrentPerform(iterations: targets.count) { i in
        let path = targets[i]
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let value = try? JSONFormat.read(data) else {
            buf[i] = .failed
            return
        }
        let outData = Data((JSONFormat.pretty(value) + "\n").utf8)
        if outData != data {
            try? outData.write(to: URL(fileURLWithPath: path), options: .atomic)
            buf[i] = .rewritten
        }
    }
}

var rewritten = 0
var failed: [String] = []
for (i, outcome) in outcomes.enumerated() {
    switch outcome {
    case .unchanged: break
    case .rewritten: rewritten += 1
    case .failed: failed.append(targets[i])
    }
}

print("formatted \(targets.count) files, rewrote \(rewritten)")
if !failed.isEmpty {
    FileHandle.standardError.write(Data(("unreadable:\n  "
        + failed.joined(separator: "\n  ") + "\n").utf8))
    exit(1)
}
