import Foundation

/// Parsed client `v100+` handshake greeting (`"API\0"` + 4-byte BE length + `"v<min>..<max>[ <connectOptions>]"`).
public struct IBClientHandshake: Sendable, Equatable {
    public let minVersion: IBServerVersion
    public let maxVersion: IBServerVersion
    public let connectOptions: String?

    public init(
        minVersion: IBServerVersion = .keelMinimum,
        maxVersion: IBServerVersion = .keelMaximum,
        connectOptions: String? = nil
    ) {
        self.minVersion = minVersion
        self.maxVersion = maxVersion
        let trimmed = connectOptions?.isEmpty == true ? nil : connectOptions
        self.connectOptions = trimmed
    }

    /// Text carried inside the initial length-prefixed handshake frame after `"API\0"`.
    public func bannerString() throws -> String {
        try IBServerVersion.handshakeBannerString(
            minVersion: minVersion,
            maxVersion: maxVersion,
            connectOptions: connectOptions
        )
    }
}

/// Parsed server `v100+` handshake reply frame (`<serverVersion>\0<connectionTime>\0`).
public struct IBServerHandshakeBanner: Sendable, Equatable {
    public let serverVersion: IBServerVersion
    public let connectionTime: String

    public init(serverVersion: IBServerVersion, connectionTime: String) {
        self.serverVersion = serverVersion
        self.connectionTime = connectionTime
    }
}

/// Payload format inside a post-handshake IB `v100+` frame.
public enum IBWirePayloadEncoding: Sendable, Hashable {
    case classic
    case protobuf
}

/// Decoded post-handshake message header + raw body payload.
public struct IBWireMessageEnvelope: Sendable, Equatable {
    /// Logical IB message ID (without the `+ 200` Protobuf offset; e.g. `1` for `TICK_PRICE`, `71` for `START_API`).
    public let messageId: Int
    /// Wire-level message ID (`messageId + 200` for Protobuf frames, `messageId` for Classic frames).
    public let rawMessageId: Int
    /// Whether `body` contains NUL-terminated classic fields or binary Protobuf fields.
    public let encoding: IBWirePayloadEncoding
    /// Message body bytes immediately following the message ID header.
    public let body: Data

    public init(
        messageId: Int,
        rawMessageId: Int,
        encoding: IBWirePayloadEncoding,
        body: Data
    ) {
        self.messageId = messageId
        self.rawMessageId = rawMessageId
        self.encoding = encoding
        self.body = body
    }
}

/// Stateless `v100+` length-prefix, handshake banner, and 4-byte `rawMsgId` (`+ 200` Protobuf offset) framing codec.
public enum IBFrameCodec {
    /// Leading 4-byte magic prefix sent once by the client before its initial version-range frame: `"API\0"`.
    public static let apiMagicHeader = Data([0x41, 0x50, 0x49, 0x00])

    /// IB `MAX_MSG_LEN` (`0xFFFFFF` = `16,777,215` bytes, 16 MiB − 1 byte).
    public static let maxPayloadLength: Int = 0x00FF_FFFF

    /// Offset added to a logical `IncomingMsgId` / `OutgoingMsgId` when the frame body is binary Protobuf (`PROTOBUF_MSG_ID = 200`).
    public static let protobufMessageIdOffset: Int = 200

    // MARK: - Big-Endian 32-Bit Helpers

    /// Appends a 4-byte big-endian signed 32-bit integer to `data`.
    public static func appendBigEndianInt32(_ value: Int32, to data: inout Data) {
        let bits = UInt32(bitPattern: value)
        appendBigEndianUInt32(bits, to: &data)
    }

    /// Appends a 4-byte big-endian unsigned 32-bit integer to `data`.
    public static func appendBigEndianUInt32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }

    /// Reads a 4-byte big-endian unsigned 32-bit integer starting at `offset` in `data`.
    public static func readBigEndianUInt32(from data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset]) << 24
        let b1 = UInt32(data[offset + 1]) << 16
        let b2 = UInt32(data[offset + 2]) << 8
        let b3 = UInt32(data[offset + 3])
        return b0 | b1 | b2 | b3
    }

    /// Reads a 4-byte big-endian signed 32-bit integer starting at `offset` in `data`.
    public static func readBigEndianInt32(from data: Data, at offset: Int) -> Int32 {
        Int32(bitPattern: readBigEndianUInt32(from: data, at: offset))
    }

    // MARK: - Raw Length-Prefixed Frames

    /// Wraps a non-empty frame `payload` (`1...maxPayloadLength` bytes) in a 4-byte big-endian length header.
    public static func encodeFrame(payload: Data) throws -> Data {
        guard !payload.isEmpty else {
            throw IBWireError.emptyFrame
        }
        guard payload.count <= maxPayloadLength else {
            throw IBWireError.frameTooLarge(length: payload.count, maxLength: maxPayloadLength)
        }
        var out = Data(capacity: 4 + payload.count)
        appendBigEndianUInt32(UInt32(payload.count), to: &out)
        out.append(payload)
        return out
    }

    /// Attempts to decode one length-prefixed frame from `data` starting at `offset` (defaults to `data.startIndex`).
    /// Returns `nil` if fewer bytes than needed for a complete frame are present; throws immediately on invalid length headers.
    public static func decodeSingleFrame(
        from data: Data,
        at offset: Int? = nil
    ) throws -> (payload: Data, bytesConsumed: Int)? {
        let start = offset ?? data.startIndex
        let available = data.endIndex - start
        guard available >= 4 else {
            return nil
        }
        let rawLength = readBigEndianUInt32(from: data, at: start)
        if rawLength == 0 {
            throw IBWireError.emptyFrame
        }
        if rawLength > UInt32(maxPayloadLength) {
            let reported = Int(clamping: rawLength)
            throw IBWireError.frameTooLarge(length: reported, maxLength: maxPayloadLength)
        }
        let frameLength = Int(rawLength)
        guard available >= 4 + frameLength else {
            return nil
        }
        let payloadStart = start + 4
        let payloadEnd = payloadStart + frameLength
        return (Data(data[payloadStart..<payloadEnd]), 4 + frameLength)
    }

    // MARK: - Handshake Framing

    /// Encodes the client's initial `v100+` handshake packet: `"API\0"` + 4-byte BE length + `"v<min>..<max>[ <connectOptions>]"`.
    /// Note that `"v<min>..<max>"` has NO trailing NUL byte (`make_initial_msg("v221..228")`).
    public static func encodeClientHandshake(
        minVersion: IBServerVersion = .keelMinimum,
        maxVersion: IBServerVersion = .keelMaximum,
        connectOptions: String? = nil
    ) throws -> Data {
        let handshake = IBClientHandshake(
            minVersion: minVersion,
            maxVersion: maxVersion,
            connectOptions: connectOptions
        )
        return try encodeClientHandshake(handshake)
    }

    /// Encodes an `IBClientHandshake` as `"API\0"` + 4-byte BE length + banner bytes.
    public static func encodeClientHandshake(_ handshake: IBClientHandshake) throws -> Data {
        let bannerText = try handshake.bannerString()
        let bannerBytes = Data(bannerText.utf8)
        let framedBanner = try encodeFrame(payload: bannerBytes)
        var packet = Data(capacity: apiMagicHeader.count + framedBanner.count)
        packet.append(apiMagicHeader)
        packet.append(framedBanner)
        return packet
    }

    /// Parses the inner payload of the client's initial version-range frame (after `"API\0"` and the 4-byte BE length prefix).
    public static func decodeClientHandshakePayload(_ payload: Data) throws -> IBClientHandshake {
        guard let text = String(data: payload, encoding: .utf8),
              ClassicFieldCodec.isPrintableASCII(text),
              text.hasPrefix("v")
        else {
            let fallback = String(decoding: payload, as: UTF8.self)
            throw IBWireError.malformedHandshakeBanner(fallback)
        }

        let versionToken: Substring
        let optionsPart: String?
        if let spaceIdx = text.firstIndex(of: " ") {
            versionToken = text[text.index(after: text.startIndex)..<spaceIdx]
            let tail = String(text[text.index(after: spaceIdx)...])
            optionsPart = tail.isEmpty ? nil : tail
        } else {
            versionToken = text[text.index(after: text.startIndex)...]
            optionsPart = nil
        }

        let minVer: Int
        let maxVer: Int
        if let rangeRange = versionToken.range(of: "..") {
            let leftStr = versionToken[..<rangeRange.lowerBound]
            let rightStr = versionToken[rangeRange.upperBound...]
            guard !leftStr.isEmpty, !rightStr.isEmpty,
                  let parsedMin = Int(leftStr),
                  let parsedMax = Int(rightStr)
            else {
                throw IBWireError.malformedHandshakeBanner(text)
            }
            minVer = parsedMin
            maxVer = parsedMax
        } else {
            guard !versionToken.isEmpty, let single = Int(versionToken) else {
                throw IBWireError.malformedHandshakeBanner(text)
            }
            minVer = single
            maxVer = single
        }

        guard minVer >= IBServerVersion.v100Envelope.rawValue, minVer <= maxVer else {
            throw IBWireError.invalidHandshakeVersionRange(min: minVer, max: maxVer)
        }

        return IBClientHandshake(
            minVersion: IBServerVersion(minVer),
            maxVersion: IBServerVersion(maxVer),
            connectOptions: optionsPart
        )
    }

    /// Encodes the server's `v100+` handshake banner reply frame: 4-byte BE length + `"<serverVersion>\0<connectionTime>\0"`.
    public static func encodeServerHandshakeBanner(
        serverVersion: IBServerVersion,
        connectionTime: String
    ) throws -> Data {
        try encodeServerHandshakeBanner(
            IBServerHandshakeBanner(serverVersion: serverVersion, connectionTime: connectionTime)
        )
    }

    /// Encodes an `IBServerHandshakeBanner` into a length-prefixed `v100+` frame.
    public static func encodeServerHandshakeBanner(_ banner: IBServerHandshakeBanner) throws -> Data {
        guard banner.serverVersion >= .v100Envelope else {
            throw IBWireError.invalidHandshakeVersionRange(
                min: banner.serverVersion.rawValue,
                max: banner.serverVersion.rawValue
            )
        }
        var writer = ClassicFieldWriter()
        writer.writeInt(banner.serverVersion.rawValue)
        try writer.writeString(banner.connectionTime)
        return try encodeFrame(payload: writer.data)
    }

    /// Decodes an `IBServerHandshakeBanner` from the inner payload of the first server frame.
    public static func decodeServerHandshakeBanner(fromFramePayload payload: Data) throws -> IBServerHandshakeBanner {
        var reader = ClassicFieldReader(data: payload)
        let versionRaw: Int
        do {
            let versionText = try reader.readString()
            guard !versionText.isEmpty, let parsed = Int(versionText), parsed >= IBServerVersion.v100Envelope.rawValue else {
                throw IBWireError.malformedHandshakeBanner(versionText)
            }
            versionRaw = parsed
        } catch let error as IBWireError {
            if case .malformedHandshakeBanner = error {
                throw error
            }
            throw IBWireError.malformedHandshakeBanner(String(decoding: payload, as: UTF8.self))
        }
        let connectionTime = try reader.readString()
        return IBServerHandshakeBanner(
            serverVersion: IBServerVersion(versionRaw),
            connectionTime: connectionTime
        )
    }

    // MARK: - Post-Handshake Message Envelope Codec

    /// Builds the inner frame payload (`messageId` header + `body`, without the outer 4-byte frame length) for `serverVersion`.
    ///
    /// - At `sv >= 201` (`.protobuf`), `rawMsgId` is written as a 4-byte big-endian `Int32` (`messageId + 200` for `.protobuf`, `messageId` for `.classic`).
    /// - At `sv < 201`, `.classic` writes `messageId` as a NUL-terminated ASCII integer (`"<messageId>\0"`), and `.protobuf` is rejected.
    public static func encodeMessagePayload(
        messageId: Int,
        encoding: IBWirePayloadEncoding,
        body: Data,
        serverVersion: IBServerVersion = .keelMaximum
    ) throws -> Data {
        switch encoding {
        case .protobuf:
            guard serverVersion.usesBinaryMessageIdHeader else {
                throw IBWireError.protobufUnsupportedForServerVersion(
                    messageId: messageId,
                    serverVersion: serverVersion.rawValue
                )
            }
            guard messageId >= 1 && messageId <= protobufMessageIdOffset else {
                throw IBWireError.invalidMessageId(messageId)
            }
            let rawMsgId = messageId + protobufMessageIdOffset
            var payload = Data(capacity: 4 + body.count)
            appendBigEndianInt32(Int32(rawMsgId), to: &payload)
            payload.append(body)
            return payload

        case .classic:
            guard (messageId >= 1 && messageId <= protobufMessageIdOffset) || messageId == -1 else {
                throw IBWireError.invalidMessageId(messageId)
            }
            if serverVersion.usesBinaryMessageIdHeader {
                var payload = Data(capacity: 4 + body.count)
                appendBigEndianInt32(Int32(messageId), to: &payload)
                payload.append(body)
                return payload
            } else {
                var writer = ClassicFieldWriter(capacity: 8 + body.count)
                writer.writeInt(messageId)
                var payload = writer.data
                payload.append(body)
                return payload
            }
        }
    }

    /// Encodes a complete length-prefixed `v100+` wire frame for `messageId`, `encoding`, and `body`.
    public static func encodeMessage(
        messageId: Int,
        encoding: IBWirePayloadEncoding,
        body: Data,
        serverVersion: IBServerVersion = .keelMaximum
    ) throws -> Data {
        let payload = try encodeMessagePayload(
            messageId: messageId,
            encoding: encoding,
            body: body,
            serverVersion: serverVersion
        )
        return try encodeFrame(payload: payload)
    }

    /// Decodes a post-handshake frame payload into its `IBWireMessageEnvelope` (`messageId`, `rawMessageId`, `encoding`, `body`).
    public static func decodeMessage(
        fromFramePayload payload: Data,
        serverVersion: IBServerVersion = .keelMaximum
    ) throws -> IBWireMessageEnvelope {
        if serverVersion.usesBinaryMessageIdHeader {
            guard payload.count >= 4 else {
                throw IBWireError.truncatedMessageHeader
            }
            let rawMsgId = Int(readBigEndianInt32(from: payload, at: payload.startIndex))
            let body = Data(payload.dropFirst(4))
            if rawMsgId > protobufMessageIdOffset {
                let logicalId = rawMsgId - protobufMessageIdOffset
                guard logicalId >= 1 && logicalId <= protobufMessageIdOffset else {
                    throw IBWireError.invalidMessageId(rawMsgId)
                }
                return IBWireMessageEnvelope(
                    messageId: logicalId,
                    rawMessageId: rawMsgId,
                    encoding: .protobuf,
                    body: body
                )
            } else {
                guard (rawMsgId >= 1 && rawMsgId <= protobufMessageIdOffset) || rawMsgId == -1 else {
                    throw IBWireError.invalidMessageId(rawMsgId)
                }
                return IBWireMessageEnvelope(
                    messageId: rawMsgId,
                    rawMessageId: rawMsgId,
                    encoding: .classic,
                    body: body
                )
            }
        } else {
            guard let nulIndex = payload.firstIndex(of: 0x00) else {
                throw IBWireError.unterminatedClassicField
            }
            let headerSlice = payload[payload.startIndex..<nulIndex]
            guard let headerStr = String(data: headerSlice, encoding: .utf8),
                  !headerStr.isEmpty,
                  let rawMsgId = Int(headerStr)
            else {
                throw IBWireError.invalidClassicInteger(String(decoding: payload[payload.startIndex..<nulIndex], as: UTF8.self))
            }
            guard (rawMsgId >= 1 && rawMsgId <= protobufMessageIdOffset) || rawMsgId == -1 else {
                throw IBWireError.invalidMessageId(rawMsgId)
            }
            let bodyStart = payload.index(after: nulIndex)
            let body = Data(payload[bodyStart..<payload.endIndex])
            return IBWireMessageEnvelope(
                messageId: rawMsgId,
                rawMessageId: rawMsgId,
                encoding: .classic,
                body: body
            )
        }
    }
}

/// Incremental byte-stream reassembler for `v100+` length-prefixed frames (and optional server-side `"API\0"` magic header).
///
/// Safely reassembles arbitrarily fragmented 1-byte chunks and splits coalesced multi-frame chunks in amortized `O(1)` time per byte.
public struct IBFrameStreamDecoder: Sendable {
    public enum Mode: Sendable, Equatable {
        /// Standard length-prefixed stream (used by the client from byte 0, and by the server after `"API\0"` is consumed).
        case lengthPrefixed
        /// Server initial state expecting the 4-byte `"API\0"` prefix before the client's length-prefixed `"v<min>..<max>"` frame.
        case awaitingClientAPIMagic
    }

    private var buffer = Data()
    private var readOffset: Int = 0
    public private(set) var mode: Mode

    public init(mode: Mode = .lengthPrefixed) {
        self.mode = mode
    }

    /// Number of unconsumed bytes currently buffered.
    public var bufferedByteCount: Int {
        buffer.count - readOffset
    }

    /// Whether partial header or frame bytes remain buffered.
    public var hasPendingBytes: Bool {
        bufferedByteCount > 0
    }

    /// Appends a newly received byte chunk to the reassembly buffer.
    public mutating func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        buffer.append(chunk)
    }

    /// Consumes the client's `"API\0"` + length-prefixed `"v<min>..<max>"` greeting when `mode == .awaitingClientAPIMagic`.
    /// Returns `nil` if more bytes are required. Transitions `mode` to `.lengthPrefixed` once the `"API\0"` prefix and banner frame succeed.
    public mutating func nextClientHandshake() throws -> IBClientHandshake? {
        if mode == .awaitingClientAPIMagic {
            guard bufferedByteCount >= 4 else {
                return nil
            }
            let magic = Data(buffer[readOffset..<(readOffset + 4)])
            guard magic == IBFrameCodec.apiMagicHeader else {
                throw IBWireError.invalidAPIMagicHeader(magic)
            }
            readOffset += 4
            mode = .lengthPrefixed
            compactIfNeeded()
        }

        guard let bannerPayload = try nextFrame() else {
            return nil
        }
        return try IBFrameCodec.decodeClientHandshakePayload(bannerPayload)
    }

    /// Pops the next complete frame payload, or returns `nil` if more bytes are needed.
    /// Validates the 4-byte big-endian length header immediately once 4 bytes are present.
    public mutating func nextFrame() throws -> Data? {
        if mode == .awaitingClientAPIMagic {
            guard bufferedByteCount >= 4 else {
                return nil
            }
            let magic = Data(buffer[readOffset..<(readOffset + 4)])
            guard magic == IBFrameCodec.apiMagicHeader else {
                throw IBWireError.invalidAPIMagicHeader(magic)
            }
            readOffset += 4
            mode = .lengthPrefixed
            compactIfNeeded()
        }

        guard let decoded = try IBFrameCodec.decodeSingleFrame(from: buffer, at: readOffset) else {
            return nil
        }
        readOffset += decoded.bytesConsumed
        compactIfNeeded()
        return decoded.payload
    }

    /// Pops all currently complete frame payloads in arrival order.
    public mutating func drainFrames() throws -> [Data] {
        var frames: [Data] = []
        while let frame = try nextFrame() {
            frames.append(frame)
        }
        return frames
    }

    /// Pops the next post-handshake `IBWireMessageEnvelope` for `serverVersion`, or returns `nil` if more bytes are needed.
    public mutating func nextMessage(serverVersion: IBServerVersion = .keelMaximum) throws -> IBWireMessageEnvelope? {
        guard let payload = try nextFrame() else {
            return nil
        }
        return try IBFrameCodec.decodeMessage(fromFramePayload: payload, serverVersion: serverVersion)
    }

    /// Verifies at stream EOF that no partial header or truncated frame bytes remain buffered.
    public func verifyCleanEOF() throws {
        if hasPendingBytes {
            throw IBWireError.unexpectedEOF(remainingBytes: bufferedByteCount)
        }
    }

    private mutating func compactIfNeeded() {
        if readOffset == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            readOffset = 0
        } else if readOffset >= 4096 && readOffset * 2 >= buffer.count {
            buffer.removeSubrange(0..<readOffset)
            readOffset = 0
        }
    }
}

/// Frames and bytes of one connection, each frame with the four bytes of its length.
public struct IBFrameTraffic: Sendable, Equatable {
    public internal(set) var framesIn = 0
    public internal(set) var bytesIn = 0
    public internal(set) var framesOut = 0
    public internal(set) var bytesOut = 0
}

/// Stateful async `v100+` frame reader/writer driving an `IBTransport` byte stream.
///
/// Reassembles fragmented transport reads and splits coalesced multi-frame reads cleanly, throwing
/// `IBWireError.unexpectedEOF` if the underlying stream closes mid-header or mid-frame.
public actor IBFrameConnection {
    let transport: any IBTransport
    /// What may leave (`H01`). Shut in every new connection.
    public nonisolated let lock: IBSendLock
    /// What went through since the connection was made (`A53`): the log proves with it that no message is missing.
    public private(set) var traffic = IBFrameTraffic()
    private var decoder: IBFrameStreamDecoder
    private var reachedEOF: Bool = false

    public init(
        transport: any IBTransport,
        mode: IBFrameStreamDecoder.Mode = .lengthPrefixed,
        readOnly: IBReadOnlySwitch = IBReadOnlySwitch()
    ) {
        self.transport = transport
        self.lock = IBSendLock(readOnly: readOnly)
        self.decoder = IBFrameStreamDecoder(mode: mode)
    }

    public func beginArrivals() async { await transport.beginArrivals() }

    public func arrivals() async -> IBTransportArrivals? { await transport.arrivals() }

    // MARK: - Outbound Helpers

    public func sendClientHandshake(
        minVersion: IBServerVersion = .keelMinimum,
        maxVersion: IBServerVersion = .keelMaximum,
        connectOptions: String? = nil
    ) async throws {
        let packet = try IBFrameCodec.encodeClientHandshake(
            minVersion: minVersion,
            maxVersion: maxVersion,
            connectOptions: connectOptions
        )
        try await transport.send(packet)
        noteSent(packet.count)
    }

    /// The other side of the wire: for tests.
    package func sendServerHandshakeBanner(
        serverVersion: IBServerVersion,
        connectionTime: String
    ) async throws {
        let packet = try IBFrameCodec.encodeServerHandshakeBanner(
            serverVersion: serverVersion,
            connectionTime: connectionTime
        )
        try await transport.send(packet)
        noteSent(packet.count)
    }

    /// Past the lock: nobody outside of `KeelWire` can call this.
    func sendFrame(payload: Data) async throws {
        let frame = try IBFrameCodec.encodeFrame(payload: payload)
        try await transport.send(frame)
        noteSent(frame.count)
    }

    /// Past the lock: nobody outside of `KeelWire` can call this.
    func sendMessage(
        messageId: Int,
        encoding: IBWirePayloadEncoding,
        body: Data,
        serverVersion: IBServerVersion = .keelMaximum
    ) async throws {
        let frame = try IBFrameCodec.encodeMessage(
            messageId: messageId,
            encoding: encoding,
            body: body,
            serverVersion: serverVersion
        )
        try await transport.send(frame)
        noteSent(frame.count)
    }

    func noteSent(_ bytes: Int) {
        traffic.framesOut += 1
        traffic.bytesOut += bytes
    }

    // MARK: - Inbound Helpers

    /// Reads the client's `"API\0"` + `"v<min>..<max>"` handshake greeting from the stream.
    public func readClientHandshake() async throws -> IBClientHandshake {
        while true {
            if let handshake = try decoder.nextClientHandshake() {
                return handshake
            }
            guard !reachedEOF, let chunk = try await transport.receive() else {
                reachedEOF = true
                throw IBWireError.unexpectedEOF(remainingBytes: decoder.bufferedByteCount)
            }
            decoder.append(chunk)
        }
    }

    /// Reads the server's initial `<serverVersion>\0<connectionTime>\0` handshake banner reply frame.
    public func readServerHandshakeBanner() async throws -> IBServerHandshakeBanner {
        guard let payload = try await readFrame() else {
            throw IBWireError.unexpectedEOF(remainingBytes: 0)
        }
        return try IBFrameCodec.decodeServerHandshakeBanner(fromFramePayload: payload)
    }

    /// Reads the next complete frame payload, or returns `nil` on clean EOF at a frame boundary.
    public func readFrame() async throws -> Data? {
        while true {
            if let frame = try decoder.nextFrame() {
                traffic.framesIn += 1
                traffic.bytesIn += frame.count + 4
                return frame
            }
            if reachedEOF {
                try decoder.verifyCleanEOF()
                return nil
            }
            guard let chunk = try await transport.receive() else {
                reachedEOF = true
                try decoder.verifyCleanEOF()
                return nil
            }
            decoder.append(chunk)
        }
    }

    /// Reads the next decoded `IBWireMessageEnvelope`, or returns `nil` on clean EOF at a frame boundary.
    public func readMessage(serverVersion: IBServerVersion = .keelMaximum) async throws -> IBWireMessageEnvelope? {
        guard let payload = try await readFrame() else {
            return nil
        }
        return try IBFrameCodec.decodeMessage(fromFramePayload: payload, serverVersion: serverVersion)
    }
}
