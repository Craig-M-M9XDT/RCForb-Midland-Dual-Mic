import Foundation
import Copus
import CSpeex

public enum RadioCodec: String { case opus = "Opus", speex = "Speex" }
public enum CodecError: Error { case initialization, invalidPacket, encodeFailed }
public final class RadioDecoder {
    public let codec: RadioCodec
    private var opus: OpaquePointer?
    private var speex: UnsafeMutableRawPointer?
    public init(_ codec: RadioCodec) throws {
        self.codec = codec
        switch codec {
        case .opus:
            var error: Int32 = 0
            opus = opus_decoder_create(48000, 1, &error)
            guard error == 0, opus != nil else { throw CodecError.initialization }
        case .speex:
            speex = rc_speex_decoder_create()
            guard speex != nil else { throw CodecError.initialization }
        }
    }
    deinit {
        if let opus = opus { opus_decoder_destroy(opus) }
        if let speex = speex { rc_speex_decoder_destroy(speex) }
    }
    public func decode(_ packet: Data) throws -> [Int16] {
        guard !packet.isEmpty, packet.count <= 8192 else { throw CodecError.invalidPacket }
        let cap = codec == .opus ? 5760 : 1600
        var pcm = [Int16](repeating: 0, count: cap)
        let n = packet.withUnsafeBytes { input in
            pcm.withUnsafeMutableBufferPointer { output -> Int32 in
                guard let bytes = input.bindMemory(to: UInt8.self).baseAddress,
                      let pcmBase = output.baseAddress else { return -1 }
                if let opus = opus {
                    return opus_decode(opus, bytes, Int32(packet.count), pcmBase, Int32(cap), 0)
                }
                return rc_speex_decode(speex, bytes, Int32(packet.count), pcmBase, Int32(cap))
            }
        }
        guard n > 0, n <= cap else { throw CodecError.invalidPacket }
        let samples = Array(pcm.prefix(Int(n)))
        return codec == .opus ? samples : Self.upsample(samples)
    }
    public static func upsample(_ input: [Int16]) -> [Int16] {
        guard let last = input.last else { return [] }
        var out: [Int16] = []; out.reserveCapacity(input.count * 6)
        for i in 0..<max(0,input.count-1) {
            let a = Float(input[i]), b = Float(input[i+1])
            for j in 0..<6 { out.append(Int16(clamping: Int(a + (b-a)*Float(j)/6))) }
        }
        out.append(contentsOf: repeatElement(last,count:6))
        return out
    }
}
/// Encoder primitives for loopback tests and future TX. No network sending here.
public final class RadioEncoder {
    public let codec: RadioCodec
    private var opus: OpaquePointer?
    private var speex: UnsafeMutableRawPointer?
    public init(_ codec: RadioCodec) throws {
        self.codec=codec
        if codec == .opus {
            var error: Int32=0
            opus=opus_encoder_create(48000,1,2048,&error)
            guard error==0, opus != nil else { throw CodecError.initialization }
        } else {
            speex=rc_speex_encoder_create()
            guard speex != nil else { throw CodecError.initialization }
        }
    }
    deinit {
        if let opus=opus { opus_encoder_destroy(opus) }
        if let speex=speex { rc_speex_encoder_destroy(speex) }
    }
    public func encode(_ input: [Int16]) throws -> Data {
        guard codec == .opus ? input.count == 960 : (input.count >= 160 && input.count <= 1600 && input.count % 160 == 0) else { throw CodecError.encodeFailed }
        var pcm=input
        var bytes=[UInt8](repeating:0,count:4096)
        let capacity=Int32(bytes.count)
        let count=Int32(pcm.count)
        let n=pcm.withUnsafeMutableBufferPointer { samples in
            bytes.withUnsafeMutableBufferPointer { output -> Int32 in
                guard let sampleBase = samples.baseAddress, let outputBase = output.baseAddress else { return -1 }
                if let opus=opus { return opus_encode(opus,sampleBase,count,outputBase,capacity) }
                return rc_speex_encode(speex,sampleBase,count,outputBase,capacity)
            }
        }
        guard n > 0, n <= capacity else { throw CodecError.encodeFailed }
        return Data(bytes.prefix(Int(n)))
    }
}
