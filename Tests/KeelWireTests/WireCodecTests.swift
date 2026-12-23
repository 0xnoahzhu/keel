import Foundation
import Testing
import KeelDomain
@testable import KeelWire
import KeelMock

@Suite("KeelWire T09 — Transport, v100+ Framing, Classic & Protobuf Wire Codecs")
struct WireCodecTests {

    // MARK: - 1. IBServerVersion (176..228) & Capability Gates

    @Test("IBServerVersion covers 176..228, Keel 221..228 range, and per-message Protobuf thresholds")
    func serverVersionRangesAndGates() throws {
        #expect(IBServerVersion.supportedRange == IBServerVersion(176)...IBServerVersion(228))
        #expect(IBServerVersion.defaultHandshakeRange == IBServerVersion(221)...IBServerVersion(228))
        #expect(IBServerVersion.keelMinimum == 221)
        #expect(IBServerVersion.keelMaximum == 228)

        let sv176: IBServerVersion = 176
        #expect(sv176.isWithinSupportedRange)
        #expect(!sv176.isWithinKeelDefaultRange)
        #expect(!sv176.usesBinaryMessageIdHeader)
        #expect(!sv176.supportsAllProtobufRequests)
        #expect(!sv176.supportsEarlySession)

        let sv200: IBServerVersion = 200
        #expect(sv200.supportsPermIdAsInt64)
        #expect(sv200.supportsErrorTime)
        #expect(sv200.supportsFullOrderPreview)
        #expect(sv200.supportsCurrentTimeInMillis)
        #expect(sv200.supportsExecutionDaysFilter)
        #expect(!sv200.usesBinaryMessageIdHeader)
        #expect(!sv200.usesProtobuf(forOutgoingMessageId: 7)) // REQ_EXECUTIONS

        let sv201: IBServerVersion = .protobuf
        #expect(sv201.usesBinaryMessageIdHeader)
        #expect(sv201.usesProtobuf(forOutgoingMessageId: 7))   // REQ_EXECUTIONS migrated at 201
        #expect(!sv201.usesProtobuf(forOutgoingMessageId: 3))  // PLACE_ORDER migrated at 203
        #expect(!sv201.usesProtobuf(forOutgoingMessageId: 71)) // START_API migrated at 213

        let sv213: IBServerVersion = .protobufRestMessages3
        #expect(sv213.supportsAllProtobufRequests)
        #expect(sv213.usesProtobuf(forOutgoingMessageId: 3))
        #expect(sv213.usesProtobuf(forOutgoingMessageId: 71))
        #expect(!sv213.usesProtobuf(forOutgoingMessageId: 108)) // REQ_CONFIG requires 219

        let sv221: IBServerVersion = .keelMinimum
        #expect(sv221.isWithinKeelDefaultRange)
        #expect(sv221.supportsCancelContractData)
        #expect(sv221.supportsConfigRead)
        #expect(sv221.supportsConfigUpdate)
        #expect(sv221.usesProtobuf(forOutgoingMessageId: 106))
        #expect(sv221.usesProtobuf(forOutgoingMessageId: 108))
        #expect(sv221.usesProtobuf(forOutgoingMessageId: 109))
        #expect(!sv221.supportsEarlySession)

        let sv228: IBServerVersion = .earlySession
        #expect(sv228.isWithinSupportedRange)
        #expect(sv228.isWithinKeelDefaultRange)
        #expect(sv228.supportsFractionalLastSize)
        #expect(sv228.supportsEarlySession)

        #expect(try IBServerVersion.handshakeBannerString() == "v221..228")
        #expect(try IBServerVersion.handshakeBannerString(minVersion: 228, maxVersion: 228) == "v228")
        #expect(
            try IBServerVersion.handshakeBannerString(minVersion: 221, maxVersion: 228, connectOptions: "+PACEAPI")
                == "v221..228 +PACEAPI"
        )

        #expect(throws: IBWireError.invalidHandshakeVersionRange(min: 228, max: 221)) {
            _ = try IBServerVersion.handshakeBannerString(minVersion: 228, maxVersion: 221)
        }
        #expect(throws: IBWireError.invalidHandshakeVersionRange(min: 99, max: 228)) {
            _ = try IBServerVersion.handshakeBannerString(minVersion: 99, maxVersion: 228)
        }
    }

    // MARK: - 2. v100+ Framing, Handshake Banners, and +200 Protobuf Offset

    @Test("v100+ client handshake, server banner reply, and 4-byte rawMsgId (+200 Protobuf offset) match wire specification")
    func v100FramingAndMessageIdEncoding() throws {
        // 1. Client greeting: "API\0" + 4-byte BE length (9) + "v221..228" (no trailing NUL)
        let greeting = try IBFrameCodec.encodeClientHandshake()
        let expectedGreeting = Data([
            0x41, 0x50, 0x49, 0x00, // "API\0"
            0x00, 0x00, 0x00, 0x09, // length = 9
            0x76, 0x32, 0x32, 0x31, 0x2E, 0x2E, 0x32, 0x32, 0x38 // "v221..228"
        ])
        #expect(greeting == expectedGreeting)

        var serverDecoder = IBFrameStreamDecoder(mode: .awaitingClientAPIMagic)
        serverDecoder.append(greeting)
        let parsedHandshake = try #require(try serverDecoder.nextClientHandshake())
        #expect(parsedHandshake == IBClientHandshake(minVersion: 221, maxVersion: 228, connectOptions: nil))
        #expect(serverDecoder.mode == .lengthPrefixed)
        #expect(!serverDecoder.hasPendingBytes)

        // 2. Server banner reply: 4-byte BE length + "228\020261222 02:20:00 US/Eastern\0"
        let timeStr = "20261222 02:20:00 US/Eastern"
        let bannerFrame = try IBFrameCodec.encodeServerHandshakeBanner(
            serverVersion: 228,
            connectionTime: timeStr
        )
        let decodedSingle = try #require(try IBFrameCodec.decodeSingleFrame(from: bannerFrame))
        #expect(decodedSingle.bytesConsumed == bannerFrame.count)
        let banner = try IBFrameCodec.decodeServerHandshakeBanner(fromFramePayload: decodedSingle.payload)
        #expect(banner.serverVersion == 228)
        #expect(banner.connectionTime == timeStr)

        // 3. Post-handshake Protobuf frame at sv 228: START_API (71) -> rawMsgId = 271 (0x0000010F)
        var startApiProto = ProtoWriter()
        startApiProto.writeInt32(fieldNumber: 1, 7) // clientId = 7
        let protoFrame = try IBFrameCodec.encodeMessage(
            messageId: 71,
            encoding: .protobuf,
            body: startApiProto.data,
            serverVersion: 228
        )
        // Outer length = 4 (rawMsgId) + 2 (tag 0x08, varint 0x07) = 6 bytes
        #expect(
            protoFrame == Data([
                0x00, 0x00, 0x00, 0x06, // frame length = 6
                0x00, 0x00, 0x01, 0x0F, // rawMsgId = 271 (71 + 200)
                0x08, 0x07              // field 1 varint = 7
            ])
        )
        let protoPayload = try #require(try IBFrameCodec.decodeSingleFrame(from: protoFrame)).payload
        let protoEnvelope = try IBFrameCodec.decodeMessage(fromFramePayload: protoPayload, serverVersion: 228)
        #expect(protoEnvelope.messageId == 71)
        #expect(protoEnvelope.rawMessageId == 271)
        #expect(protoEnvelope.encoding == .protobuf)
        #expect(protoEnvelope.body == Data([0x08, 0x07]))

        // 4. Parameterless Protobuf message (0-byte body, e.g. OPEN_ORDER_END = 53 -> rawMsgId = 253)
        let emptyProtoFrame = try IBFrameCodec.encodeMessage(
            messageId: 53,
            encoding: .protobuf,
            body: Data(),
            serverVersion: 228
        )
        #expect(emptyProtoFrame == Data([0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0xFD]))
        let emptyEnvelope = try IBFrameCodec.decodeMessage(
            fromFramePayload: Data(emptyProtoFrame.dropFirst(4)),
            serverVersion: 228
        )
        #expect(emptyEnvelope.messageId == 53)
        #expect(emptyEnvelope.rawMessageId == 253)
        #expect(emptyEnvelope.encoding == .protobuf)
        #expect(emptyEnvelope.body.isEmpty)

        // 5. Classic frame at sv >= 201 (binary rawMsgId <= 200) vs sv 200 (ASCII "71\0")
        var classicBody = ClassicFieldWriter()
        classicBody.writeInt(2) // version
        classicBody.writeInt(7) // clientId
        try classicBody.writeString("")

        let classicAt205 = try IBFrameCodec.encodeMessage(
            messageId: 71,
            encoding: .classic,
            body: classicBody.data,
            serverVersion: 205
        )
        let env205 = try IBFrameCodec.decodeMessage(
            fromFramePayload: Data(classicAt205.dropFirst(4)),
            serverVersion: 205
        )
        #expect(env205.messageId == 71)
        #expect(env205.rawMessageId == 71)
        #expect(env205.encoding == .classic)
        #expect(env205.body == classicBody.data)

        let classicAt200 = try IBFrameCodec.encodeMessage(
            messageId: 71,
            encoding: .classic,
            body: classicBody.data,
            serverVersion: 200
        )
        let env200 = try IBFrameCodec.decodeMessage(
            fromFramePayload: Data(classicAt200.dropFirst(4)),
            serverVersion: 200
        )
        #expect(env200.messageId == 71)
        #expect(env200.rawMessageId == 71)
        #expect(env200.encoding == .classic)
        #expect(env200.body == classicBody.data)

        // Protobuf rejected below sv 201
        #expect(throws: IBWireError.protobufUnsupportedForServerVersion(messageId: 71, serverVersion: 200)) {
            _ = try IBFrameCodec.encodeMessage(
                messageId: 71,
                encoding: .protobuf,
                body: Data(),
                serverVersion: 200
            )
        }

        // Empty and oversized length headers rejected immediately
        #expect(throws: IBWireError.emptyFrame) {
            _ = try IBFrameCodec.encodeFrame(payload: Data())
        }
        #expect(throws: IBWireError.emptyFrame) {
            _ = try IBFrameCodec.decodeSingleFrame(from: Data([0x00, 0x00, 0x00, 0x00]))
        }
        #expect(throws: IBWireError.frameTooLarge(length: 0x0100_0000, maxLength: IBFrameCodec.maxPayloadLength)) {
            _ = try IBFrameCodec.decodeSingleFrame(from: Data([0x01, 0x00, 0x00, 0x00]))
        }
    }

    // MARK: - 3. Fragmented & Coalesced Stream Reassembly Over MockTransport

    @Test("1-byte fragmentation and irregular chunk boundaries reassemble handshake and frames over MockTransport")
    func fragmentedStreamReassemblyOverMockTransport() async throws {
        // Every send is fragmented down to 1 single byte at a time!
        let pair = MockTransportPair(initiallyConnected: true, maxWriteChunkSize: 1)
        let clientConn = IBFrameConnection(transport: pair.client, mode: .lengthPrefixed)
        let serverConn = IBFrameConnection(transport: pair.server, mode: .awaitingClientAPIMagic)

        try await pair.client.connect()
        try await pair.server.connect()
        #expect(await pair.client.isConnected)
        #expect(await pair.server.isConnected)

        let serverTask = Task { () throws -> (IBClientHandshake, [IBWireMessageEnvelope]) in
            let greeting = try await serverConn.readClientHandshake()
            try await serverConn.sendServerHandshakeBanner(
                serverVersion: 228,
                connectionTime: "20261222 02:20:00 US/Eastern"
            )

            var received: [IBWireMessageEnvelope] = []
            while let msg = try await serverConn.readMessage(serverVersion: 228) {
                received.append(msg)
            }
            return (greeting, received)
        }

        // Client sends handshake + 3 frames (split 1 byte at a time by client's maxWriteChunkSize = 1,
        // and the third frame explicitly split with irregular sizes [2, 1, 3, 1, 5]).
        try await clientConn.sendClientHandshake(minVersion: 221, maxVersion: 228, connectOptions: "+PACEAPI")
        let serverBanner = try await clientConn.readServerHandshakeBanner()
        #expect(serverBanner.serverVersion == 228)
        #expect(serverBanner.connectionTime == "20261222 02:20:00 US/Eastern")

        var proto1 = ProtoWriter()
        proto1.writeInt32(fieldNumber: 1, 101)
        proto1.writeString(fieldNumber: 2, "DU0000000")
        try await clientConn.sendMessage(messageId: 71, encoding: .protobuf, body: proto1.data, serverVersion: 228)

        var classic2 = ClassicFieldWriter()
        try classic2.writeString("NVDA")
        classic2.writeInt(100)
        try await clientConn.sendMessage(messageId: 9, encoding: .classic, body: classic2.data, serverVersion: 228)

        var proto3 = ProtoWriter()
        proto3.writeString(fieldNumber: 1, "AAPL")
        proto3.writeDouble(fieldNumber: 2, 243.15)
        let rawFrame3 = try IBFrameCodec.encodeMessage(
            messageId: 1,
            encoding: .protobuf,
            body: proto3.data,
            serverVersion: 228
        )
        try await pair.client.sendFragmented(rawFrame3, chunkSizes: [2, 1, 3, 1, 5])

        // Server replies with a burst of 25 frames coalesced into a single write, then closes cleanly.
        var coalescedFrames: [Data] = []
        for idx in 1...25 {
            var body = ProtoWriter()
            body.writeInt32(fieldNumber: 1, Int32(idx))
            body.writeDouble(fieldNumber: 3, 185.0 + Double(idx) * 0.25)
            body.writeString(fieldNumber: 4, "100")
            coalescedFrames.append(
                try IBFrameCodec.encodeMessage(
                    messageId: 1, // TICK_PRICE -> rawMsgId 201
                    encoding: .protobuf,
                    body: body.data,
                    serverVersion: 228
                )
            )
        }
        try await pair.server.sendCoalesced(coalescedFrames)
        await pair.client.close()

        let (handshakeOnServer, serverMessages) = try await serverTask.value
        #expect(handshakeOnServer == IBClientHandshake(minVersion: 221, maxVersion: 228, connectOptions: "+PACEAPI"))
        #expect(serverMessages.count == 3)
        #expect(serverMessages[0].messageId == 71)
        #expect(serverMessages[0].rawMessageId == 271)
        #expect(serverMessages[0].encoding == .protobuf)
        #expect(serverMessages[1].messageId == 9)
        #expect(serverMessages[1].rawMessageId == 9)
        #expect(serverMessages[1].encoding == .classic)
        #expect(serverMessages[2].messageId == 1)
        #expect(serverMessages[2].rawMessageId == 201)
        #expect(serverMessages[2].encoding == .protobuf)

        // Verify client drains all 25 coalesced frames from the single inbound chunk
        // even though server closes right after sending.
        await pair.server.close()
        var clientEnvelopes: [IBWireMessageEnvelope] = []
        while let env = try await clientConn.readMessage(serverVersion: 228) {
            clientEnvelopes.append(env)
        }
        #expect(clientEnvelopes.count == 25)
        for (offset, env) in clientEnvelopes.enumerated() {
            #expect(env.messageId == 1)
            #expect(env.rawMessageId == 201)
            var reader = ProtoReader(data: env.body)
            var reqId: Int32?
            var price: Double?
            var size: String?
            while let tag = try reader.nextTag() {
                switch tag.fieldNumber {
                case 1: reqId = try reader.readInt32()
                case 3: price = try reader.readDouble()
                case 4: size = try reader.readString()
                default: try reader.skipField(wireType: tag.wireType)
                }
            }
            #expect(reqId == Int32(offset + 1))
            #expect(price == 185.0 + Double(offset + 1) * 0.25)
            #expect(size == "100")
        }
    }

    @Test("MockTransport handles truncated mid-frame EOF, disconnected errors, fault injection, and task cancellation cleanly")
    func mockTransportFaultsTruncationAndCancellation() async throws {
        // 1. Disconnected pair rejects send/receive until connected, and supports connect fault injection
        let disconnected = MockTransportPair(initiallyConnected: false)
        #expect(!(await disconnected.client.isConnected))
        await #expect(throws: IBTransportError.notConnected) {
            try await disconnected.client.send(Data([0x01]))
        }
        await #expect(throws: IBTransportError.notConnected) {
            _ = try await disconnected.client.receive()
        }

        disconnected.client.failNextConnect(with: .connectionRefused("Gateway offline"))
        await #expect(throws: IBTransportError.connectionRefused("Gateway offline")) {
            try await disconnected.client.connect()
        }
        // Subsequent connect succeeds once the one-shot error is consumed
        try await disconnected.client.connect()
        try await disconnected.server.connect()
        #expect(await disconnected.client.isConnected)

        // 2. Send & receive fault injection
        disconnected.client.failNextSend(with: .ioFailure("Broken pipe"))
        await #expect(throws: IBTransportError.ioFailure("Broken pipe")) {
            try await disconnected.client.send(Data([0xAA]))
        }

        let parkedReceiveTask = Task {
            try await disconnected.server.receive()
        }
        await disconnected.server.waitForParkedReader()
        disconnected.server.failReceive(with: .timedOut)
        await #expect(throws: IBTransportError.timedOut) {
            _ = try await parkedReceiveTask.value
        }

        // 3. Task cancellation while parked in receive() throws CancellationError without hanging
        let cancellableTask = Task {
            try await disconnected.server.receive()
        }
        await disconnected.server.waitForParkedReader()
        cancellableTask.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await cancellableTask.value
        }

        await disconnected.client.close()
        await disconnected.server.close()

        // 4. Truncated mid-frame EOF throws IBWireError.unexpectedEOF
        let truncatedPair = MockTransportPair()
        let readerConn = IBFrameConnection(transport: truncatedPair.server)
        // Declared frame length = 10 bytes, but only 3 payload bytes arrive before EOF
        try await truncatedPair.client.send([0x00, 0x00, 0x00, 0x0A, 0x01, 0x02, 0x03])
        await truncatedPair.client.close()
        await #expect(throws: IBWireError.unexpectedEOF(remainingBytes: 7)) {
            _ = try await readerConn.readFrame()
        }
        await truncatedPair.server.close()

        // 5. AsyncThrowingStream incomingChunks() yields chunks in order and finishes cleanly on EOF
        let streamPair = MockTransportPair()
        try await streamPair.client.send(Data([0x10, 0x20]))
        try await streamPair.client.send(Data([0x30, 0x40, 0x50]))
        await streamPair.client.close()
        var collected = Data()
        for try await chunk in streamPair.server.incomingChunks() {
            collected.append(chunk)
        }
        #expect(collected == Data([0x10, 0x20, 0x30, 0x40, 0x50]))
        #expect(streamPair.client.allSentBytes() == Data([0x10, 0x20, 0x30, 0x40, 0x50]))
        #expect(streamPair.client.totalBytesSent == 5)
        #expect(streamPair.server.totalBytesReceived == 5)
        await streamPair.server.close()
    }

    // MARK: - 4. Binary Protobuf Codec (Zero Bytes for nil, All Wire Types, Nested Sub-Messages)

    @Test("ProtoWriter emits zero bytes for nil / empty fields and preserves explicit proto3 optional zeros")
    func protobufNilOmissionAndExplicitZeroPresence() throws {
        var emptyWriter = ProtoWriter()
        emptyWriter.writeVarint(fieldNumber: 1, nil)
        emptyWriter.writeInt32(fieldNumber: 2, nil)
        emptyWriter.writeInt64(fieldNumber: 3, nil)
        emptyWriter.writeUInt32(fieldNumber: 4, nil)
        emptyWriter.writeUInt64(fieldNumber: 5, nil)
        emptyWriter.writeSInt32(fieldNumber: 6, nil)
        emptyWriter.writeSInt64(fieldNumber: 7, nil)
        emptyWriter.writeBool(fieldNumber: 8, nil)
        emptyWriter.writeTrueBool(fieldNumber: 9, nil)
        emptyWriter.writeTrueBool(fieldNumber: 10, false)
        emptyWriter.writeFixed32(fieldNumber: 11, nil)
        emptyWriter.writeSFixed32(fieldNumber: 12, nil)
        emptyWriter.writeFixed64(fieldNumber: 13, nil)
        emptyWriter.writeSFixed64(fieldNumber: 14, nil)
        emptyWriter.writeFloat(fieldNumber: 15, nil)
        emptyWriter.writeDouble(fieldNumber: 16, nil)
        emptyWriter.writeString(fieldNumber: 17, nil)
        emptyWriter.writeNonEmptyString(fieldNumber: 18, nil)
        emptyWriter.writeNonEmptyString(fieldNumber: 19, "")
        emptyWriter.writeBytes(fieldNumber: 20, nil)
        emptyWriter.writeSubmessage(fieldNumber: 21, nil)
        emptyWriter.writeNestedMessage(fieldNumber: 22, omitIfEmpty: true) { child in
            child.writeInt32(fieldNumber: 1, nil)
        }
        emptyWriter.writePackedInt32(fieldNumber: 23, [])
        emptyWriter.writePackedDouble(fieldNumber: 24, [])
        emptyWriter.writeRepeatedStrings(fieldNumber: 25, [])
        emptyWriter.writeRepeatedSubmessages(fieldNumber: 26, [])
        emptyWriter.writeStringMap(fieldNumber: 27, [:])

        #expect(emptyWriter.isEmpty)
        #expect(emptyWriter.data.isEmpty)
        #expect(emptyWriter.data.count == 0)

        // Conversely, explicit optional zero/false/empty values DO emit tags & values so hasField() is true
        var explicitZeroWriter = ProtoWriter()
        explicitZeroWriter.writeInt32(fieldNumber: 1, 0)
        explicitZeroWriter.writeBool(fieldNumber: 2, false)
        explicitZeroWriter.writeDouble(fieldNumber: 3, 0.0)
        explicitZeroWriter.writeString(fieldNumber: 4, "")
        explicitZeroWriter.writeNestedMessage(fieldNumber: 5, omitIfEmpty: false) { _ in }
        #expect(!explicitZeroWriter.data.isEmpty)

        var reader = ProtoReader(data: explicitZeroWriter.data)
        var seenFields: Set<Int> = []
        while let tag = try reader.nextTag() {
            seenFields.insert(tag.fieldNumber)
            switch tag.fieldNumber {
            case 1: #expect(try reader.readInt32() == 0)
            case 2: #expect(try reader.readBool() == false)
            case 3: #expect(try reader.readDouble() == 0.0)
            case 4: #expect(try reader.readString() == "")
            case 5:
                let sub = try reader.readSubmessage()
                #expect(sub.isAtEnd)
            default:
                Issue.record("Unexpected field \(tag.fieldNumber)")
            }
        }
        #expect(seenFields == [1, 2, 3, 4, 5])
    }

    @Test("Protobuf varint, ZigZag, fixed32/64, float/double, UTF-8 string, sub-message, map, packed repeated, and unknown-field round-trips")
    func protobufAllWireTypesRoundTrip() throws {
        // Verify canonical ZigZag golden vectors first
        #expect(ProtoZigZag.encode32(0) == 0)
        #expect(ProtoZigZag.encode32(-1) == 1)
        #expect(ProtoZigZag.encode32(1) == 2)
        #expect(ProtoZigZag.encode32(-2) == 3)
        #expect(ProtoZigZag.encode32(.max) == 0xFFFF_FFFE)
        #expect(ProtoZigZag.encode32(.min) == 0xFFFF_FFFF)
        #expect(ProtoZigZag.decode32(0xFFFF_FFFE) == .max)
        #expect(ProtoZigZag.decode32(0xFFFF_FFFF) == .min)

        #expect(ProtoZigZag.encode64(0) == 0)
        #expect(ProtoZigZag.encode64(-1) == 1)
        #expect(ProtoZigZag.encode64(1) == 2)
        #expect(ProtoZigZag.encode64(-2) == 3)
        #expect(ProtoZigZag.encode64(.max) == 0xFFFF_FFFF_FFFF_FFFE)
        #expect(ProtoZigZag.encode64(.min) == 0xFFFF_FFFF_FFFF_FFFF)
        #expect(ProtoZigZag.decode64(0xFFFF_FFFF_FFFF_FFFE) == .max)
        #expect(ProtoZigZag.decode64(0xFFFF_FFFF_FFFF_FFFF) == .min)

        // Verify negative int32 (-1, NO_VALID_ID) encodes as standard 10-byte sign-extended varint
        var negIntWriter = ProtoWriter()
        negIntWriter.writeInt32(fieldNumber: 1, -1)
        #expect(
            negIntWriter.data == Data([
                0x08,
                0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01
            ])
        )
        var negIntReader = ProtoReader(data: negIntWriter.data)
        let negTag = try #require(try negIntReader.nextTag())
        #expect(negTag.fieldNumber == 1)
        #expect(try negIntReader.readInt32() == -1)

        // Build rich composite message with nested sub-messages, maps, packed arrays, and injected unknown fields
        var writer = ProtoWriter()
        writer.writeInt32(fieldNumber: 1, -42)
        writer.writeInt32(fieldNumber: 2, .min)
        writer.writeInt32(fieldNumber: 3, .max)
        writer.writeInt64(fieldNumber: 4, -9_000_000_000_123)
        writer.writeUInt32(fieldNumber: 5, 300)
        writer.writeUInt64(fieldNumber: 6, .max)
        writer.writeSInt32(fieldNumber: 7, -123_456)
        writer.writeSInt64(fieldNumber: 8, -9_876_543_210_123)
        writer.writeBool(fieldNumber: 9, true)
        writer.writeFixed32(fieldNumber: 10, 0xDEAD_BEEF)
        writer.writeSFixed32(fieldNumber: 11, -77_777)
        writer.writeFixed64(fieldNumber: 12, 0x0123_4567_89AB_CDEF)
        writer.writeSFixed64(fieldNumber: 13, -123_456_789_012_345)
        writer.writeFloat(fieldNumber: 14, -12.5)
        writer.writeDouble(fieldNumber: 15, 185.0625)
        writer.writeString(fieldNumber: 16, "DU0000000 · NVDA · \u{7B80}\u{4F53}\u{4E2D}\u{6587} · \u{0627}\u{0644}\u{0639}\u{0631}\u{0628}\u{064A}\u{0629}")
        writer.writeBytes(fieldNumber: 17, Data([0x00, 0xFF, 0x10, 0x7F]))

        // Nested sub-message (Contract -> ComboLeg)
        writer.writeNestedMessage(fieldNumber: 18) { contract in
            contract.writeInt32(fieldNumber: 1, 4_815_747)
            contract.writeString(fieldNumber: 2, "NVDA")
            contract.writeString(fieldNumber: 3, "STK")
            contract.writeNestedMessage(fieldNumber: 14) { leg in
                leg.writeInt32(fieldNumber: 1, 712_345_678)
                leg.writeInt32(fieldNumber: 2, 1)
                leg.writeString(fieldNumber: 3, "BUY")
            }
        }

        // Packed repeated scalars + unpacked extra element on same field number
        writer.writePackedInt32(fieldNumber: 19, [-10, 0, 250, 65_536])
        writer.writeInt32(fieldNumber: 19, 999) // appended unpacked element
        writer.writePackedDouble(fieldNumber: 20, [184.86, 185.02, 185.10])
        writer.writeDouble(fieldNumber: 20, 185.06) // appended unpacked element
        writer.writeRepeatedStrings(fieldNumber: 21, ["SMART", "NASDAQ", "ARCA"])
        writer.writeStringMap(fieldNumber: 22, ["adaptivePriority": "Normal", "startTime": "09:30:00 US/Eastern"])

        // Inject unknown future fields of all 4 standard wire types to test forward-compatible skipField
        writer.writeVarint(fieldNumber: 90, 12_345)
        writer.writeFixed64(fieldNumber: 91, 0xAAAA_BBBB_CCCC_DDDD)
        writer.writeString(fieldNumber: 92, "future-gateway-field")
        writer.writeFixed32(fieldNumber: 93, 0x1122_3344)

        var reader = ProtoReader(data: writer.data)
        var f1: Int32?
        var f2: Int32?
        var f3: Int32?
        var f4: Int64?
        var f5: UInt32?
        var f6: UInt64?
        var f7: Int32?
        var f8: Int64?
        var f9: Bool?
        var f10: UInt32?
        var f11: Int32?
        var f12: UInt64?
        var f13: Int64?
        var f14: Float?
        var f15: Double?
        var f16: String?
        var f17: Data?
        var nestedSymbol: String?
        var nestedConId: Int32?
        var nestedLegConId: Int32?
        var nestedLegAction: String?
        var repeatedInts: [Int32] = []
        var repeatedDoubles: [Double] = []
        var repeatedStrings: [String] = []
        var algoMap: [String: String] = [:]

        while let tag = try reader.nextTag() {
            switch tag.fieldNumber {
            case 1: f1 = try reader.readInt32()
            case 2: f2 = try reader.readInt32()
            case 3: f3 = try reader.readInt32()
            case 4: f4 = try reader.readInt64()
            case 5: f5 = try reader.readUInt32()
            case 6: f6 = try reader.readUInt64()
            case 7: f7 = try reader.readSInt32()
            case 8: f8 = try reader.readSInt64()
            case 9: f9 = try reader.readBool()
            case 10: f10 = try reader.readFixed32()
            case 11: f11 = try reader.readSFixed32()
            case 12: f12 = try reader.readFixed64()
            case 13: f13 = try reader.readSFixed64()
            case 14: f14 = try reader.readFloat()
            case 15: f15 = try reader.readDouble()
            case 16: f16 = try reader.readString()
            case 17: f17 = try reader.readBytes()
            case 18:
                var contractSub = try reader.readSubmessage()
                while let cTag = try contractSub.nextTag() {
                    switch cTag.fieldNumber {
                    case 1: nestedConId = try contractSub.readInt32()
                    case 2: nestedSymbol = try contractSub.readString()
                    case 14:
                        var legSub = try contractSub.readSubmessage()
                        while let lTag = try legSub.nextTag() {
                            switch lTag.fieldNumber {
                            case 1: nestedLegConId = try legSub.readInt32()
                            case 3: nestedLegAction = try legSub.readString()
                            default: try legSub.skipField(wireType: lTag.wireType)
                            }
                        }
                    default:
                        try contractSub.skipField(wireType: cTag.wireType)
                    }
                }
            case 19:
                try reader.readRepeatedInt32(wireType: tag.wireType, into: &repeatedInts)
            case 20:
                try reader.readRepeatedDouble(wireType: tag.wireType, into: &repeatedDoubles)
            case 21:
                repeatedStrings.append(try reader.readString())
            case 22:
                try reader.readStringMapEntry(into: &algoMap)
            default:
                try reader.skipField(wireType: tag.wireType)
            }
        }

        #expect(reader.isAtEnd)
        #expect(f1 == -42)
        #expect(f2 == .min)
        #expect(f3 == .max)
        #expect(f4 == -9_000_000_000_123)
        #expect(f5 == 300)
        #expect(f6 == .max)
        #expect(f7 == -123_456)
        #expect(f8 == -9_876_543_210_123)
        #expect(f9 == true)
        #expect(f10 == 0xDEAD_BEEF)
        #expect(f11 == -77_777)
        #expect(f12 == 0x0123_4567_89AB_CDEF)
        #expect(f13 == -123_456_789_012_345)
        #expect(f14 == -12.5)
        #expect(f15 == 185.0625)
        #expect(f16 == "DU0000000 · NVDA · \u{7B80}\u{4F53}\u{4E2D}\u{6587} · \u{0627}\u{0644}\u{0639}\u{0631}\u{0628}\u{064A}\u{0629}")
        #expect(f17 == Data([0x00, 0xFF, 0x10, 0x7F]))
        #expect(nestedConId == 4_815_747)
        #expect(nestedSymbol == "NVDA")
        #expect(nestedLegConId == 712_345_678)
        #expect(nestedLegAction == "BUY")
        #expect(repeatedInts == [-10, 0, 250, 65_536, 999])
        #expect(repeatedDoubles == [184.86, 185.02, 185.10, 185.06])
        #expect(repeatedStrings == ["SMART", "NASDAQ", "ARCA"])
        #expect(algoMap == ["adaptivePriority": "Normal", "startTime": "09:30:00 US/Eastern"])
    }

    @Test("ProtoReader rejects malformed varints, truncated fields, invalid UTF-8, and excessive sub-message recursion")
    func protobufMalformedInputRejection() throws {
        // 11-byte varint / overflow on 10th byte
        var overflowReader = ProtoReader(data: Data([0x08, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x02]))
        _ = try overflowReader.nextTag()
        #expect(throws: IBWireError.malformedProtoVarint) {
            _ = try overflowReader.readRawVarint()
        }

        // Truncated length-delimited string claiming 50 bytes with only 2 bytes present
        var truncReader = ProtoReader(data: Data([0x12, 0x32, 0x41, 0x42]))
        _ = try truncReader.nextTag()
        #expect(throws: IBWireError.truncatedProtoField) {
            _ = try truncReader.readString()
        }

        // Invalid UTF-8 bytes inside string field
        var badUTF8Reader = ProtoReader(data: Data([0x12, 0x02, 0xFF, 0xFE]))
        _ = try badUTF8Reader.nextTag()
        #expect(throws: IBWireError.invalidProtoUTF8) {
            _ = try badUTF8Reader.readString()
        }

        // Recursion depth limit enforcement
        var nested = Data()
        for _ in 0..<6 {
            var wrap = ProtoWriter()
            wrap.writeSubmessage(fieldNumber: 1, nested)
            nested = wrap.data
        }
        var shallowReader = ProtoReader(data: nested, maxRecursionDepth: 3)
        #expect(throws: IBWireError.protoRecursionLimitExceeded(maxDepth: 3)) {
            for _ in 0..<6 {
                _ = try shallowReader.nextTag()
                shallowReader = try shallowReader.readSubmessage()
            }
        }
    }

    // MARK: - 5. Classic NUL-Delimited Field & Sentinel Codec

    @Test("ClassicFieldCodec round-trips NUL fields, IB unset sentinels, fractional decimals, option greeks, and TagValues")
    func classicNulFieldsAndSentinelDecoding() throws {
        var writer = ClassicFieldWriter()
        try writer.writeString("DU0000000")
        try writer.writeString("")                    // empty string
        writer.writeInt32(42)
        writer.writeOptionalInt32(nil)                // emits ""\0
        writer.writeOptionalInt32(.max)               // Int32.max sentinel -> emits ""\0
        writer.writeInt32(.max)                       // explicit "2147483647\0" on wire
        writer.writeOptionalInt64(nil)                // emits ""\0
        writer.writeInt64(.max)                       // explicit "9223372036854775807\0" on wire
        try writer.writeDouble(243.10)
        writer.writeOptionalDouble(nil)               // emits ""\0
        try writer.writeString("1.7976931348623157E308") // explicit DBL_MAX string on wire
        try writer.writeDouble(.infinity)             // "Infinity\0"
        // Option computation greeks & metrics: -1, -2, DBL_MAX, and valid negative delta -0.45
        try writer.writeDouble(-1.0)
        try writer.writeDouble(-2.0)
        try writer.writeString("1.7976931348623157E308")
        try writer.writeDouble(-0.45)
        try writer.writeDouble(-1.0)                  // uncomputed impliedVol
        try writer.writeDouble(0.325)                 // valid impliedVol
        // Fractional share/volume decimals & UNSET_DECIMAL (2^127 - 1)
        try writer.writeString("93378.555271")
        try writer.writeString(IBWireSentinels.unsetDecimalString)
        writer.writeBool(true)
        writer.writeBool(false)
        writer.writeOptionalBool(nil)
        writer.writeInt32(.max)                       // optional bool Int32.max sentinel
        try writer.writeString("Apple\\u0020Inc.")
        try writer.writeTagValues([("adaptivePriority", "Normal"), ("maxPctVol", "0.1")])

        var reader = ClassicFieldReader(data: writer.data)
        #expect(reader.remainingFieldCount == 26)
        #expect(try reader.readString() == "DU0000000")
        #expect(try reader.readOptionalString() == nil)
        #expect(try reader.readInt32() == 42)
        #expect(try reader.readInt32() == 0)          // empty required int -> 0
        #expect(try reader.readOptionalInt32() == nil)
        #expect(try reader.readOptionalInt32() == nil) // "2147483647" -> nil
        #expect(try reader.readOptionalInt64() == nil)
        #expect(try reader.readOptionalInt64() == nil) // "9223372036854775807" -> nil
        #expect(try reader.readDouble() == 243.10)
        #expect(try reader.readDouble() == 0.0)       // empty required double -> 0.0
        #expect(try reader.readOptionalDouble() == nil) // DBL_MAX -> nil
        #expect(try reader.readDouble() == .infinity)
        #expect(try reader.readOptionGreek() == -1.0) // the delta of a put far in the money
        #expect(try reader.readOptionGreek() == nil)  // -2 -> nil
        #expect(try reader.readOptionGreek() == nil)  // DBL_MAX -> nil
        #expect(try reader.readOptionGreek() == -0.45) // valid negative greek preserved
        #expect(try reader.readNonNegativeOptionMetric() == nil) // -1 IV -> nil
        #expect(try reader.readNonNegativeOptionMetric() == 0.325)
        #expect(try reader.readOptionalDecimal() == Decimal(string: "93378.555271"))
        #expect(try reader.readOptionalDecimal() == nil) // 2^127 - 1 UNSET_DECIMAL -> nil
        #expect(try reader.readBool() == true)
        #expect(try reader.readBool() == false)
        #expect(try reader.readOptionalBool() == nil)
        #expect(try reader.readOptionalBool() == nil) // 2147483647 -> nil
        #expect(try reader.readUnicodeUnescapedString() == "Apple Inc.")
        let tags = try reader.readTagValues()
        #expect(tags.count == 2)
        #expect(tags[0].key == "adaptivePriority" && tags[0].value == "Normal")
        #expect(tags[1].key == "maxPctVol" && tags[1].value == "0.1")
        #expect(!reader.hasMore)

        // Quote -1 with size 0 -> nil ("no quote", GATEWAY-FACTS.md)
        #expect(IBWireSentinels.normalizeQuotePrice(-1.0, size: 0) == nil)
        #expect(IBWireSentinels.normalizeQuotePrice(185.20, size: 100) == 185.20)

        // Printable ASCII guard & unterminated field guard
        #expect(throws: IBWireError.invalidClassicCharacter(field: "BAD\0NUL")) {
            var bad = ClassicFieldWriter()
            try bad.writeString("BAD\0NUL")
        }
        #expect(throws: IBWireError.invalidClassicCharacter(field: "\u{975E}ASCII")) {
            var bad = ClassicFieldWriter()
            try bad.writeString("\u{975E}ASCII")
        }
        #expect(throws: IBWireError.unterminatedClassicField) {
            _ = try ClassicFieldCodec.splitFields(Data([0x41, 0x42, 0x43]))
        }
    }
}
