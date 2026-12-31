import Foundation
import zlib

enum GzipError: LocalizedError {
    case openFailed
    case inflateFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .openFailed: return "Failed to initialize gzip decompressor."
        case .inflateFailed(let code): return "Failed to decompress model archive (zlib \(code))."
        }
    }
}

enum GzipDecompressor {
    /// Streams a gzip file on disk into an uncompressed destination file without loading the full archive into RAM.
    static func decompressFile(at sourceURL: URL, to destinationURL: URL) throws {
        let input = try FileHandle(forReadingFrom: sourceURL)
        defer { try? input.close() }

        FileManager.default.createFile(atPath: destinationURL.path, contents: nil)
        let output = try FileHandle(forWritingTo: destinationURL)
        defer { try? output.close() }

        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            MAX_WBITS + 32,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { throw GzipError.openFailed }
        defer { inflateEnd(&stream) }

        let chunkSize = 64 * 1024
        var outBuffer = [UInt8](repeating: 0, count: chunkSize)

        while true {
            let chunk = try input.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }

            try chunk.withUnsafeBytes { rawIn in
                guard let inPtr = rawIn.bindMemory(to: Bytef.self).baseAddress else { return }
                stream.next_in = UnsafeMutablePointer(mutating: inPtr)
                stream.avail_in = uInt(chunk.count)

                while stream.avail_in > 0 {
                    let status: Int32 = outBuffer.withUnsafeMutableBytes { rawOut in
                        guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else {
                            return Z_DATA_ERROR
                        }
                        stream.next_out = outPtr
                        stream.avail_out = uInt(chunkSize)
                        return inflate(&stream, Z_NO_FLUSH)
                    }

                    let produced = chunkSize - Int(stream.avail_out)
                    if produced > 0 {
                        try output.write(contentsOf: outBuffer[0..<produced])
                    }

                    if status == Z_STREAM_END {
                        return
                    }
                    if status != Z_OK && status != Z_BUF_ERROR {
                        throw GzipError.inflateFailed(status)
                    }
                }
            }
        }
    }
}
