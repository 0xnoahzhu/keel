import Darwin
import Foundation
import KeelDomain
import KeelStorage

// A small program that writes a log and ends in ways that a test cannot end itself. Usage: KeelLogProbe <root folder> <what>
//   force           writes lines at once, says "ready" and is ended by force without a word
//   half            is ended by force after half of a line has reached the file
//   many <word>     writes 2,000 lines as fast as it can and ends in order
//   cost            measures what the caller pays (by hand, with an optimized build)
//   minutes         keeps 200 messages of the last minutes and is ended by force
//   hang            blocks its main thread for eight seconds while it is watched, and ends in order
//   hang-force      the same, and is ended by force after 3.5 seconds
//   hold            writes one line, says "ready" and goes on running until its input ends

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = CommandLine.arguments
guard arguments.count >= 3 else {
    print("usage: KeelLogProbe <root folder> force|half|many|hold|cost|minutes|hang|hang-force")
    exit(2)
}
let root = URL(filePath: arguments[1], directoryHint: .isDirectory)
let word = arguments.count > 3 ? arguments[3] : ""
let about = LogAbout(version: "1.0", commit: "probe", system: "test", language: "en")
// However busy the computer is, it goes on writing at once: a caller that hands over is a test of its own.
let patient = LogLimits(longestWait: .seconds(60))

@Sendable func endByForce() -> Never {
    kill(getpid(), SIGKILL)
    while true { pause() }
}

switch arguments[2] {
case "force":
    let writer = LogWriter(rootDirectory: root, about: about, limits: patient)
    for index in 1...1_000 { writer.log.write(.do, "step", ["index": index]) }
    print("ready \(writer.run)")
    endByForce()

case "half":
    let writer = LogWriter(
        rootDirectory: root, about: about, macClock: SystemClock(), limits: patient, homeDirectory: NSHomeDirectory(),
        timeZone: { "America/New_York" },
        write: { descriptor, buffer in
            let text = String(decoding: buffer, as: UTF8.self)
            guard text.contains("the last words") else { return Darwin.write(descriptor, buffer.baseAddress, buffer.count) }
            _ = Darwin.write(descriptor, buffer.baseAddress, buffer.count / 2)
            endByForce()
        }
    )
    writer.log.write(.do, "step", ["index": 1])
    print("ready \(writer.run)")
    writer.log.write(.do, "step", ["said": "the last words"])

case "many":
    let writer = LogWriter(rootDirectory: root, about: about)
    for index in 1...2_000 {
        writer.log.write(.out, "message", ["index": index, "word": word, "filling": String(repeating: word, count: 40)],
                         atOnce: index % 3 == 0)
    }
    writer.end(why: "done")
    print("ready \(writer.run)")

case "hold":
    let writer = LogWriter(rootDirectory: root, about: about, limits: patient)
    writer.log.write(.do, "step", ["index": 1])
    print("ready \(writer.run)")
    while readLine() != nil {}
    writer.end(why: "done")

case "minutes":
    let writer = LogWriter(rootDirectory: root, about: about, limits: patient)
    let minutes = LastMinutes(writer: writer)
    for index in 0..<200 {
        minutes.keep(LastMinutesMessage(direction: .in, connection: 1, content: .frame(Data([UInt8(index)]), serverVersion: 228)))
    }
    minutes.writeWhatWaits()
    print("ready \(writer.run)")
    endByForce()

case "hang", "hang-force":
    let writer = LogWriter(rootDirectory: root, about: about, limits: patient)
    let minutes = LastMinutes(writer: writer)
    let watch = HangWatch(writer: writer, minutes: minutes)
    minutes.keep(LastMinutesMessage(direction: .in, connection: 1, content: .frame(Data([1]), serverVersion: 228)))
    writer.log.write(.do, "open-chain")
    writer.writeWhatWaits()
    @inline(never) @Sendable func theLongWait() { usleep(8_000_000) }
    print("ready \(writer.run)")
    if arguments[2] == "hang-force" { DispatchQueue.global().asyncAfter(deadline: .now() + 5.5) { endByForce() } }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        if arguments[2] == "hang-force" { while true { theLongWait() } }
        theLongWait()
    }
    writer.whenWritten([.app]) { line in
        guard line.event == "hung" else { return }
        DispatchQueue.main.async {
            watch.end()
            minutes.end()
            writer.end(why: "done")
            exit(0)
        }
    }
    watch.start()
    // Not dispatchMain(): that ends the main thread and lets others work for it, which no app does.
    RunLoop.main.run()

case "cost":
    let writer = LogWriter(rootDirectory: root, about: about, limits: patient)
    let clock = ContinuousClock()
    let prices = clock.measure {
        for index in 0..<100_000 {
            writer.log.count(.broker, "quote", of: "SYM\(index % 50)", ["bid": 184.34, "ask": 184.36, "last": 184.35, "size": index])
        }
    }
    print("a counted price: \(prices / 100_000)")
    var waits: [Duration] = []
    for index in 0..<10_000 {
        waits.append(clock.measure {
            writer.log.write(.order, "sent", [
                "order": index, "orderId": "1042", "symbol": "NVDA", "side": OrderSide.buy, "quantity": 100, "limit": 184.35,
                "account": "DU7654321", "said": "Limit 184.35, good for the day"
            ])
        })
    }
    waits.sort()
    print("a line written at once: half \(waits[5_000]), 99 of 100 \(waits[9_900]), longest \(waits[9_999])")
    writer.end(why: "done")

default:
    print("unknown: \(arguments[2])")
    exit(2)
}
