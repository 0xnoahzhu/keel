import Foundation
import KeelDomain
import KeelWire

/// The history of IBKR that goes away and comes back, and running candles that end with nothing to show (`A110`).
extension IBBroker {
    /// IBKR says that its farm of American candles is not there, and nothing has come from it since then: nothing is asked for again.
    var isHistoryAway: Bool { farms.historyFarm?.connectivity == .broken && !hasHistoryAnswered }

    /// `165` about a running question: the farm has gone away under it. IBKR says that it connects again, not that the series goes on.
    static func saysHistoryIsCutOff(_ error: IBClassifiedError) -> Bool {
        error.code == 165 && error.message.localizedCaseInsensitiveContains("disconnect")
    }

    /// The Gateway has said something of a farm.
    func historyFarmChanged(from before: BrokerFarmConnectivity?) {
        let now = farms.historyFarm?.connectivity
        guard now != before else { return }
        if now == .broken { (hasHistoryAnswered, historyAwaySince) = (false, clock.now) } else if before != nil || now == .connected { historyIsBack() }
    }

    /// An answer of the history weighs more than what was said of its farm.
    func historyAnswered() {
        guard farms.historyFarm?.connectivity == .broken, !hasHistoryAnswered else { return }
        hasHistoryAnswered = true
        historyIsBack()
    }

    /// Everything that waits is asked for at once, and so is every series that was cut off and has not said a word since then.
    private func historyIsBack() {
        for (key, line) in barLines {
            guard let cutOffAt = line.cutOffAt, line.isComplete, !line.isReplaying, !line.waitsToAsk else { continue }
            barLines[key]?.stoodStillAt = line.stoodStillAt ?? cutOffAt
            barLines[key]?.waitsToAsk = true
        }
        askForEndedBars()
        askForSilentTapes()
    }

    func askForSilentTapes() {
        // The single trades come from the same servers: a tape without a word since then is asked for again (seen on 2026-12-24).
        guard let since = historyAwaySince, connection.isConnected, !isHistoryAway else { return }
        historyAwaySince = nil
        for line in tapeLines.values where line.hasLine && line.isHeld && (line.cameAt ?? .distantPast) < since {
            guard let target = line.target else { continue }
            Task { [client, log] in await log.attempt("ask for the trades again") { try await client.renewTickByTick(target: target) } }
        }
    }

    /// The farm has gone away under a running series. Its return asks for it again; without a word about the farm the series is asked for
    /// when nothing has come over it for a minute.
    func barsCutOff(_ key: IBLiveBarStreamKey, line id: UUID, at moment: Date) {
        barLines[key]?.cutOffAt = moment
        Task { [weak self, clock] in
            guard (try? await clock.sleep(seconds: 60)) != nil else { return }
            await self?.staysCutOff(key, line: id, since: moment)
        }
    }

    private func staysCutOff(_ key: IBLiveBarStreamKey, line id: UUID, since moment: Date) {
        guard !isHistoryAway, let line = barLines[key], line.id == id, line.cutOffAt == moment, line.isComplete, !line.isReplaying else { return }
        if line.stoodStillAt == nil { barLines[key]?.stoodStillAt = moment }
        barsEnded(key)
    }

    /// The Gateway has the question for the candles since the end. Without an answer it would count as on its way for ever.
    func limitReplay(_ key: IBLiveBarStreamKey, line id: UUID) {
        guard barLines[key]?.id == id, barLines[key]?.isReplaying == true else { return }
        barLines[key]?.limit?.cancel()
        let (clock, timeout) = (self.clock, configuration.answerSeconds)
        barLines[key]?.limit = Task { [weak self] in
            guard (try? await clock.sleep(seconds: timeout)) != nil else { return }
            await self?.replayDidNotCome(key, line: id)
        }
    }

    private func replayDidNotCome(_ key: IBLiveBarStreamKey, line id: UUID) {
        guard let line = barLines[key], line.id == id, line.isReplaying else { return }
        log.write(.line, "candles-not-answered", LogFields(contract: line.contract).with(["interval": line.interval]))
        barsEnded(key)
    }

    /// A trade of a contract whose running series had none to show: now there is one, and nobody waits for the end of a long pause.
    func tradeCame(contractId: String, at moment: Date?) {
        guard let moment else { return }
        for (key, line) in barLines where line.waitsToAsk && line.contract.id == contractId {
            guard let foundNothingAt = line.foundNothingAt, moment > foundNothingAt, clock.now.timeIntervalSince(foundNothingAt) >= 15
            else { continue }
            Task { await self.askForEndedBars(key) }
        }
    }
}
