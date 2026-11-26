import Foundation

// StripPngMetadata.swift - Removes ancillary metadata (EXIF, XMP, textual,
// timestamp and similar tooling blocks) from PNG files and from PNG streams
// embedded inside macOS .icns containers, preserving exact pixel content.
// Usage: swift scripts/StripPngMetadata.swift <path>...

/// Rewriter that keeps only color-critical chunks and image data.
enum MetadataStripper {

    /// The eight-byte PNG signature every valid container starts with.
    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// The four-byte magic of an Apple icon container.
    private static let icnsMagic = Array("icns".utf8)

    /// Minimal set of PNG chunk types required to preserve exact pixels and
    /// color rendering. Ancillary chunks such as eXIf and XML:com.adobe.xmp
    /// are intentionally absent and therefore removed during rewriting.
    private static let allowedChunkTypes: Set<[UInt8]> = [
        Array("IHDR".utf8),
        Array("sRGB".utf8),
        Array("gAMA".utf8),
        Array("cHRM".utf8),
        Array("IDAT".utf8),
        Array("IEND".utf8)
    ]

    /// Resolves user-provided file arguments. Some Swift toolchains expose
    /// raw frontend flags and place user arguments after a "--" separator.
    /// - Returns: File paths supplied on the command line.
    static func resolveInputPaths() -> [String] {
        let arguments = CommandLine.arguments
        if let separatorIndex = arguments.firstIndex(of: "--") {
            return Array(arguments.dropFirst(separatorIndex + 1))
        }
        return Array(arguments.dropFirst())
    }

    /// Decodes a big-endian 32-bit unsigned integer from a data slice.
    /// - Parameter bytes: Four raw bytes in big-endian order.
    /// - Returns: The decoded unsigned integer.
    private static func readUInt32(_ bytes: Data.SubSequence) -> Int {
        bytes.reduce(0) { ($0 << 8) | Int($1) }
    }

    /// Encodes an unsigned integer as four big-endian bytes.
    /// - Parameter value: Integer fitting in 32 bits.
    /// - Returns: Four encoded bytes.
    private static func writeUInt32(_ value: Int) -> [UInt8] {
        [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
    }

    /// Rewrites raw PNG data using the chunk whitelist.
    /// - Parameter data: Complete PNG byte stream.
    /// - Returns: Cleaned PNG byte stream.
    private static func cleanPNG(_ data: Data) throws -> Data {
        guard data.count >= pngSignature.count,
              Array(data.prefix(pngSignature.count)) == pngSignature else {
            throw NSError(
                domain: "MetadataStripper",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Not a valid PNG stream"]
            )
        }

        var cleaned = Data()
        cleaned.append(contentsOf: pngSignature)

        var offset = pngSignature.count
        while offset + 12 <= data.count {
            let length = readUInt32(data[offset..<offset + 4])
            let typeStart = offset + 4
            let chunkEnd = offset + 12 + length
            guard chunkEnd <= data.count else {
                throw NSError(
                    domain: "MetadataStripper",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "Malformed PNG chunk"]
                )
            }
            let chunkType = Array(data[typeStart..<typeStart + 4])
            if allowedChunkTypes.contains(chunkType) {
                cleaned.append(contentsOf: data[offset..<chunkEnd])
            }
            offset = chunkEnd
        }
        return cleaned
    }

    /// Rewrites an icns container by cleaning every embedded PNG entry and
    /// recomputing entry and container length fields.
    /// - Parameter data: Complete icns byte stream.
    /// - Returns: Cleaned icns byte stream.
    private static func cleanICNS(_ data: Data) throws -> Data {
        guard Array(data.prefix(4)) == icnsMagic else {
            throw NSError(
                domain: "MetadataStripper",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Not a valid icns container"]
            )
        }

        var cleaned = Data()
        cleaned.append(contentsOf: icnsMagic)
        // Placeholder total length; patched once all entries are rewritten.
        cleaned.append(contentsOf: [0, 0, 0, 0])

        var offset = 8
        while offset + 8 <= data.count {
            let entryType = Array(data[offset..<offset + 4])
            let entryLength = readUInt32(data[offset + 4..<offset + 8])
            guard entryLength >= 8, offset + entryLength <= data.count else {
                throw NSError(
                    domain: "MetadataStripper",
                    code: 4,
                    userInfo: [NSLocalizedDescriptionKey: "Malformed icns entry"]
                )
            }
            var body = data.subdata(in: (offset + 8)..<(offset + entryLength))
            if body.prefix(8).elementsEqual(pngSignature) {
                body = try cleanPNG(body)
            }
            cleaned.append(contentsOf: entryType)
            cleaned.append(contentsOf: writeUInt32(8 + body.count))
            cleaned.append(body)
            offset += entryLength
        }

        guard offset == data.count else {
            throw NSError(
                domain: "MetadataStripper",
                code: 5,
                userInfo: [NSLocalizedDescriptionKey: "Trailing bytes in icns container"]
            )
        }
        cleaned.replaceSubrange(4..<8, with: writeUInt32(cleaned.count))
        return cleaned
    }

    /// Rewrites one file in place via a temporary file so an interrupted run
    /// never leaves a truncated asset behind. The format is detected from
    /// the leading magic bytes.
    /// - Parameter path: Filesystem path of a PNG or icns file.
    static func strip(path: String) throws {
        let url = URL(fileURLWithPath: path)
        let source = try Data(contentsOf: url)

        let cleaned: Data
        if source.prefix(8).elementsEqual(pngSignature) {
            cleaned = try cleanPNG(source)
        } else if source.prefix(4).elementsEqual(icnsMagic) {
            cleaned = try cleanICNS(source)
        } else {
            throw NSError(
                domain: "MetadataStripper",
                code: 6,
                userInfo: [NSLocalizedDescriptionKey: "Unsupported file format: \(path)"]
            )
        }

        let temporaryURL = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).tmp")
        try cleaned.write(to: temporaryURL, options: .atomic)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temporaryURL, to: url)
    }
}

// Command-line entry point: one or more PNG/icns paths are cleaned in order.
let inputPaths = MetadataStripper.resolveInputPaths()
guard !inputPaths.isEmpty else {
    fputs("Usage: swift StripPngMetadata.swift <png-or-icns-path>...\n", stderr)
    exit(2)
}
for path in inputPaths {
    try MetadataStripper.strip(path: path)
    print("Stripped metadata: \(path)")
}
