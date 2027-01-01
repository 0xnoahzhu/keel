import Foundation
import KeelCore
import KeelMock

/// Lets everything that is due at this moment of the test clock come to its end before the clock goes on.
///
/// What the broker does goes over several actors and the disk. That takes real time and none of the test clock: a clock that is moved on
/// after a fixed moment runs ahead of it, and the sooner the emptier the Mac is. So the desk waits until the Gateway has got no further
/// question and the broker has told nothing new twice in a row.
@MainActor
func settle(_ store: KeelStore, _ gateway: MockGateway, _ log: BrokerEventLog) async {
    var last = -1, quiet = 0
    for _ in 0..<40 where quiet < 2 {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(5))
        await store.flushBrokerEvents()
        let signs = await gateway.requests.count + log.count
        quiet = signs == last ? quiet + 1 : 0
        last = signs
    }
}
