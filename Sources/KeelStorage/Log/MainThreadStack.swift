import Darwin
import Foundation
import Runtime

/// What a thread of Keel is doing, written down by Keel itself: no other program is started, so macOS has nothing to ask the person.
///
/// The thread is stopped for a moment, a hundred times, and the addresses of the functions it is in are copied. While it stands, it may
/// hold the lock of `malloc`, of the Swift runtime or of anything else: whoever waited for one of them would wait for good. So
/// everything between stopping and going on is in `look`, which allocates nothing, takes no lock and calls four functions of the
/// kernel. Names are looked up when the thread runs again.
enum MainThreadStack {
    struct Limits: Sendable, Hashable {
        var looks = 100
        var pause: TimeInterval = 0.01
        /// The most functions of one look; of a deeper stack the outer ones are left out.
        var frames = 128
        var lines = 200
    }

    enum Failure: String, Error {
        case processor = "this processor is not arm64"
        case thread = "the thread could not be stopped"
        case over = "the thread went on before the first look"
    }

    /// The addresses of one look: where the thread stood, its link register, then the return addresses from the inside to the outside.
    struct Look: Sendable, Hashable {
        var position: UInt
        var link: UInt
        var callers: [UInt]
        /// There were more functions than a look takes.
        var isCut = false
    }

    /// Addresses signed by the system carry the signature above these bits, and Swift marks frames of async functions there.
    static let addressBits: UInt = 0x7FFF_FFFF_FFFF

#if arch(arm64)
    private static let task = task_self_trap()

    /// Stops the thread, copies its addresses into `room`, lets it go on. The number of addresses: none when the registers could not be
    /// read, -1 when the thread could not be stopped.
    ///
    /// **Nothing here may allocate, lock, log, or call Objective-C or the Swift runtime**, in a debug build too. `@_noLocks` makes the
    /// compiler refuse everything of the kind; `_unsafePerformance` excepts one call to the kernel each, and nothing else may stand in
    /// its braces. All memory is taken beforehand.
    @_noLocks @inline(never)
    private static func look(
        at thread: thread_act_t, of task: mach_port_t,
        registers: UnsafeMutablePointer<natural_t>, registerCount: UnsafeMutablePointer<mach_msg_type_number_t>,
        pair: UnsafeMutablePointer<UInt>, pairAddress: vm_address_t, pairSize: UnsafeMutablePointer<vm_size_t>,
        into room: UnsafeMutablePointer<UInt>, most: Int
    ) -> Int {
        guard _unsafePerformance({ thread_suspend(thread) }) == KERN_SUCCESS else { return -1 }
        var count = 0
        if _unsafePerformance({ thread_get_state(thread, ARM_THREAD_STATE64, registers, registerCount) }) == KERN_SUCCESS {
            // Two halves each: x0 to x28, then the frame pointer (29), the link register (30), the stack pointer (31), the position (32).
            room[0] = UInt(registers[64]) | (UInt(registers[65]) &<< 32)
            room[1] = UInt(registers[60]) | (UInt(registers[61]) &<< 32)
            count = 2
            var frame = (UInt(registers[58]) | (UInt(registers[59]) &<< 32)) & 0x7FFF_FFFF_FFFF
            while count < most {
                let address = frame
                guard address != 0, address & 7 == 0,
                      _unsafePerformance({ vm_read_overwrite(task, address, 16, pairAddress, pairSize) }) == KERN_SUCCESS
                else { break }
                room[count] = pair[1]
                count = count &+ 1
                frame = pair[0] & 0x7FFF_FFFF_FFFF
                // The stack grows downwards: a caller stands above.
                if frame <= address { break }
            }
        }
        _ = _unsafePerformance({ thread_resume(thread) })
        return count
    }
#endif

    /// Looks at a thread other than the one that calls. `goesOn` is asked before each look, while the thread runs.
    static func looks(at thread: thread_act_t, _ limits: Limits = Limits(), while goesOn: () -> Bool = { true }) throws(Failure) -> [Look] {
#if arch(arm64)
        let own = mach_thread_self()
        defer { mach_port_deallocate(task, own) }
        // With a reference of its own the name cannot pass to another thread, the calling one for example, when this one ends.
        guard thread != own, mach_port_mod_refs(task, thread, MACH_PORT_RIGHT_SEND, 1) == KERN_SUCCESS else { throw .thread }
        defer { mach_port_deallocate(task, thread) }

        let registerCount = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let registers = UnsafeMutablePointer<natural_t>.allocate(capacity: Int(registerCount))
        registers.initialize(repeating: 0, count: Int(registerCount))
        let count = UnsafeMutablePointer<mach_msg_type_number_t>.allocate(capacity: 1)
        let pair = UnsafeMutablePointer<UInt>.allocate(capacity: 2)
        pair.initialize(repeating: 0, count: 2)
        let pairSize = UnsafeMutablePointer<vm_size_t>.allocate(capacity: 1)
        // One for the link register, which is no function of its own most of the time.
        let most = max(limits.frames, 1) + 1
        let room = UnsafeMutablePointer<UInt>.allocate(capacity: most)
        room.initialize(repeating: 0, count: most)
        defer {
            registers.deallocate()
            count.deallocate()
            pair.deallocate()
            pairSize.deallocate()
            room.deallocate()
        }

        var looks: [Look] = []
        for number in 0..<limits.looks {
            if number > 0 { Thread.sleep(forTimeInterval: limits.pause) }
            guard goesOn() else { break }
            count.initialize(to: registerCount)
            pairSize.initialize(to: 0)
            let found = look(
                at: thread, of: task, registers: registers, registerCount: count, pair: pair, pairAddress: vm_address_t(bitPattern: pair),
                pairSize: pairSize, into: room, most: most
            )
            if found < 0 {
                // It has ended. What was seen before stays.
                guard looks.isEmpty else { break }
                throw .thread
            }
            guard found >= 2 else { continue }
            let callers = (2..<found).map { room[$0] & addressBits }
            looks.append(Look(
                position: room[0] & addressBits, link: room[1] & addressBits, callers: callers.filter { $0 != 0 },
                isCut: found == most && callers.last != 0
            ))
        }
        guard !looks.isEmpty else { throw .over }
        return looks
#else
        throw .processor
#endif
    }

    // MARK: - Names

    /// A function with the image it is in, without the folder of the image.
    struct Function: Sendable, Hashable {
        var image: String
        var name: String
    }

    private struct Place {
        var function: Function
        var offset: UInt
        var start: UInt
    }

    /// Looks up each address once.
    private struct Names {
        private var known: [UInt: Place?] = [:]

        /// A return address belongs to the instruction before it: a call can be the last one of a function.
        mutating func place(of address: UInt, isReturn: Bool) -> Place? {
            if let place = known[address] { return place }
            var place = Self.lookUp(isReturn ? address &- 1 : address)
            if isReturn { place?.offset &+= 1 }
            known[address] = .some(place)
            return place
        }

        private static func lookUp(_ address: UInt) -> Place? {
            var info = Dl_info()
            guard let pointer = UnsafeRawPointer(bitPattern: address), dladdr(pointer, &info) != 0, let file = info.dli_fname else { return nil }
            let image = String(cString: file).split(separator: "/").last.map(String.init) ?? "?"
            guard let symbol = info.dli_sname, let start = info.dli_saddr else {
                return Place(function: Function(image: image, name: "?"), offset: address &- UInt(bitPattern: info.dli_fbase), start: 0)
            }
            return Place(
                function: Function(image: image, name: readable(String(cString: symbol))),
                offset: address &- UInt(bitPattern: start), start: UInt(bitPattern: start)
            )
        }
    }

    /// The name of a Swift function as it stands in the source.
    static func readable(_ symbol: String) -> String {
        let name = symbol.hasPrefix("$s") || symbol.hasPrefix("_$s") ? (try? demangle(symbol)) ?? symbol : symbol
        return name.count > 200 ? name.prefix(200) + "…" : name
    }

    // MARK: - The record

    private struct Frame {
        var function: Function
        var offset: UInt
    }

    private final class Node {
        let function: Function
        var count = 0
        var offsets: [UInt: Int] = [:]
        var inner: [Function: Node] = [:]

        init(_ function: Function) { self.function = function }

        /// The most frequent first, and always in the same order.
        var sorted: [Node] {
            inner.values.sorted { ($1.count, $0.function.name, $0.function.image) < ($0.count, $1.function.name, $1.function.image) }
        }

        var line: String {
            guard !function.image.isEmpty else { return function.name }
            let offset = offsets.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 0
            return "\(function.name)  (in \(function.image)) + \(offset)\(offsets.count > 1 ? ", …" : "")"
        }
    }

    /// The functions of a look from the inside to the outside.
    private static func frames(of look: Look, _ names: inout Names, _ limits: Limits) -> [Frame] {
        let inner = names.place(of: look.position, isReturn: false)
        var places = [inner]
        // A function that calls nothing, or has only begun, keeps its caller nowhere but in the link register. In every other one the
        // register still says where its own last call came back to, or the same as the first caller.
        if look.link != 0, look.link != look.callers.first, let caller = names.place(of: look.link, isReturn: true),
           inner?.start != caller.start || inner?.function.image != caller.function.image {
            places.append(caller)
        }
        places += look.callers.map { names.place(of: $0, isReturn: true) }
        var frames = places.map { place in
            place.map { Frame(function: $0.function, offset: $0.offset) } ?? Frame(function: Function(image: "?", name: "?"), offset: 0)
        }
        if look.isCut {
            frames.append(Frame(function: Function(image: "", name: "(the outer functions are left out: a look goes \(limits.frames) deep)"), offset: 0))
        }
        return frames
    }

    /// The looks as a text: first where the thread stood most often, then all of them as a tree. Names of images and functions, no paths.
    static func text(of looks: [Look], _ limits: Limits = Limits()) -> String {
        var names = Names()
        let stacks = looks.map { frames(of: $0, &names, limits) }
        let root = Node(Function(image: "", name: ""))
        var same: [[Function]: (count: Int, first: Int)] = [:]
        for (number, stack) in stacks.enumerated() {
            same[stack.map(\.function), default: (0, number)].count += 1
            var node = root
            for frame in stack.reversed() {
                let next = node.inner[frame.function] ?? Node(frame.function)
                node.inner[frame.function] = next
                next.count += 1
                next.offsets[frame.offset, default: 0] += 1
                node = next
            }
        }

        var lines = ["Keel looked \(looks.count) times at its main thread, \(Int((limits.pause * 1_000).rounded())) ms apart."]
        if let most = same.values.max(by: { ($0.count, $1.first) < ($1.count, $0.first) }) {
            lines += ["", "Where it stood most often (\(most.count) of \(looks.count)), the innermost function first:"]
            lines += stacks[most.first].prefix(15).map { "    \($0.function.name)  (in \($0.function.image))" }
        }
        lines += ["", "Call graph, the most frequent first:"]
        var open = root.sorted.reversed().map { (node: $0, depth: 1) }
        while let (node, depth) = open.popLast() {
            lines.append("\(String(repeating: " ", count: 3 + depth))\(node.count) \(node.line)")
            open += node.sorted.reversed().map { ($0, depth + 1) }
        }
        if lines.count > limits.lines {
            let left = lines.count - limits.lines + 1
            lines = lines.prefix(limits.lines - 1) + ["    (\(left) more lines are left out)"]
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
