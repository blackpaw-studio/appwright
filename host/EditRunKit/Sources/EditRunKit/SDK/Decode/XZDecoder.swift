import Compression
import Foundation

/// Streaming decoder for one .xz stream (a pbzx chunk), on Apple's Compression framework
/// (`COMPRESSION_LZMA` decodes the xz container). Checked against every needed chunk of the
/// Xcode 27.2 .xip, fed in 1-, 7- and 60 KB pieces: output identical to liblzma.
/// One decoder per stream; feed it any split of the input, then call `finish`.
/// With `COMPRESSION_ZLIB` it decodes one raw deflate stream instead (zip entries).
final class XZDecoder {
    enum Failure: Error, Equatable {
        case corrupt
        case truncated
        case trailingData
    }

    private static let outputCapacity = 64 * 1024
    private var stream: compression_stream
    private let output: UnsafeMutablePointer<UInt8>
    private var ended = false

    init(algorithm: compression_algorithm = COMPRESSION_LZMA) throws {
        stream = compression_stream(dst_ptr: UnsafeMutablePointer(bitPattern: 1)!, dst_size: 0,
                                    src_ptr: UnsafePointer(bitPattern: 1)!, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, algorithm) == COMPRESSION_STATUS_OK else {
            throw Failure.corrupt
        }
        output = .allocate(capacity: Self.outputCapacity)
    }

    deinit {
        compression_stream_destroy(&stream)
        output.deallocate()
    }

    /// Decodes as much of `bytes` as possible, emitting output in pieces of at most 64 KB.
    func feed(_ bytes: UnsafeRawBufferPointer, emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard let base = bytes.baseAddress, !bytes.isEmpty else { return }
        guard !ended else { throw Failure.trailingData }
        stream.src_ptr = base.assumingMemoryBound(to: UInt8.self)
        stream.src_size = bytes.count
        try run(finalize: false, emit: emit)
        if ended && stream.src_size > 0 { throw Failure.trailingData }
    }

    /// Flushes the rest; throws `.truncated` if the input ended before the stream did.
    func finish(emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard !ended else { return }
        stream.src_size = 0
        try run(finalize: true, emit: emit)
        guard ended else { throw Failure.truncated }
    }

    private func run(finalize: Bool, emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        let flags = finalize ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
        while true {
            stream.dst_ptr = output
            stream.dst_size = Self.outputCapacity
            let inputBefore = stream.src_size
            let status = compression_stream_process(&stream, flags)
            let produced = Self.outputCapacity - stream.dst_size
            let progressed = produced > 0 || stream.src_size < inputBefore
            if produced > 0 { try emit(UnsafeRawBufferPointer(start: output, count: produced)) }
            switch status {
            case COMPRESSION_STATUS_END:
                ended = true
                return
            case COMPRESSION_STATUS_OK:
                if stream.dst_size == 0 { continue }  // output buffer filled: more is pending
                guard progressed else { throw finalize ? Failure.truncated : Failure.corrupt }
                if finalize || stream.src_size > 0 { continue }
                return  // input used up: wait for the next feed
            default:
                throw finalize ? Failure.truncated : Failure.corrupt
            }
        }
    }
}
