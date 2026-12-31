import Foundation
import KeelDomain
import KeelStorage

// The stamps, and taking over what another Mac holds (`PLAN.md` A50). The rules are in `KeelDomain/TwoMacs`, the stamps in `ChangeBook`.

extension KeelStore {
    // MARK: - At the start

    /// Lists and alerts of before `A50` have ids that another Mac gives too.
    func giveRandomIds() async {
        if let ids = try? await watchlistStore.giveListsRandomIds(), !ids.isEmpty {
            func renamed(_ id: String) -> String { ids[id] ?? id }
            chartsGridState.activeSetId = renamed(chartsGridState.activeSetId)
            chartsGridState.poppedOutWindows = chartsGridState.poppedOutWindows.map {
                ChartPopOutWindowState(setId: renamed($0.setId), x: $0.x, y: $0.y, width: $0.width, height: $0.height, keepOnTop: $0.keepOnTop)
            }
            chartsGridState.popOutScreenFrames = Dictionary(uniqueKeysWithValues: chartsGridState.popOutScreenFrames.map { (renamed($0.key), $0.value) })
            chartsGridState.rememberedPopOutFramesBySetId = Dictionary(
                uniqueKeysWithValues: chartsGridState.rememberedPopOutFramesBySetId.map { (renamed($0.key), $0.value) }
            )
            await saveWorkspaceLayout()
        }
        try? await marketDisk.alerts.giveAlertsRandomIds()
        if hasAlertsOfItsOwn { try? await diskStore.giveAlertsRandomIds() }
    }

    /// Compares what the stores hold with what they held when they were written last.
    func beginChangeBook() async {
        let brought = WatchlistWorkspaceSnapshot(lists: watchlistStore.firstLists)
        let first = PersonData(
            lists: brought.personData.lists,
            alerts: hasAlertsOfItsOwn ? [] : firstStart.alerts.filter { !$0.belongsToAccount }.map { PersonAlert($0, account: nil) },
            lockStocks: lockSymbolList.defaultUserSymbols.map(\.lockStock),
            settings: KeelSettings().personSettings.merging(brought.personData.settings) { $1 }.merging(Self.firstLayoutSettings) { $1 }
        )
        guard let held = try? await personDataInStores() else { return }
        await diskStore.beginChangeBook(first: first, held: held, clock: diskStore.clock)
        anotherMac.removeSharedFile()
    }

    private func personDataInStores() async throws(StorageError) -> PersonData {
        let lists = try await watchlistStore.snapshot().personData
        let settings = try await settingsStore.current().personData
        let stocks = try await lockSymbolList.snapshot().userSymbols.map(\.lockStock)
        let alerts = try await diskStore.alertsOfEveryone().map { PersonAlert($0.rule, account: $0.account) }
        return PersonData(
            lists: lists.lists, alerts: alerts, lockStocks: stocks,
            settings: settings.settings.merging(lists.settings) { $1 }.merging(layoutSettings) { $1 }, riskPerTrade: settings.riskPerTrade
        )
    }

    // MARK: - Taking over

    /// Joins what `other` holds with what is here, all of it or nothing. The statements come first: they are the most, and the disk
    /// would refuse them first.
    func takeOver(_ other: PersonState, _ statements: StatementsToTake) async throws(AnotherMacProblem) -> ImportReceipt {
        _ = try await ownState()
        let filesBefore = try await ownFiles()
        let statementsBefore: StatementsBefore
        do {
            statementsBefore = try await tradeHistory.database.takeIn(
                statements.incoming, fills: statements.fills, removing: statements.removed
            ).before
        } catch {
            throw .history
        }
        // Only now: an alert can sound and turn itself off while the statements are written.
        let own: (mac: MacNumber, state: PersonState, statements: [String: Stamped<Bool>])
        do {
            own = try await ownState()
        } catch {
            _ = try? await tradeHistory.database.putBack(statementsBefore)
            throw error
        }
        let hereBefore = await diskStore.personDataHere
        let joined = own.state.joined(with: other)
        await diskStore.beginTakingOver()
        let hereAfter: PersonData
        do {
            hereAfter = try await put(joined.data, over: PersonPart.allCases)
            try await diskStore.endTakingOver(joined, here: hereAfter, statements: statements.marks)
        } catch {
            for part in PersonPart.allCases { try? await diskStore.putBack(part, from: filesBefore) }
            await diskStore.stopTakingOver(own.state, here: hereBefore, statements: own.statements)
            _ = try? await tradeHistory.database.putBack(statementsBefore)
            await readAgain(PersonPart.allCases)
            await showWhatWasTaken()
            throw (error as? PersonFileProblem).map { .ownFile($0.fileName) } ?? .ownFile(fileName(of: error))
        }
        await showWhatWasTaken()
        // When they cannot be read just now, an undo takes back only what came, and does not compare bytes.
        let filesAfter = (try? await ownFiles()) ?? PersonFiles()
        return ImportReceipt(
            stateBefore: own.state, stateAfter: joined, marksBefore: own.statements, marksAfter: statements.marks,
            hereBefore: hereBefore, hereAfter: hereAfter, filesBefore: filesBefore, filesAfter: filesAfter,
            statements: statementsBefore
        )
    }

    /// Takes an import back. A file that nothing has changed since is byte by byte the one of before; elsewhere only what the import
    /// brought goes, and what was changed since then stays.
    func takeBack(_ box: ReceiptBox) async throws {
        let receipt = box.receipt
        do {
            try await takeBack(receipt)
            anotherMac.undone()
        } catch {
            anotherMac.undoFailed(error)
            throw error
        }
    }

    private func takeBack(_ receipt: ImportReceipt) async throws(AnotherMacProblem) {
        await saveWorkspaceLayout()
        let now = try await ownState()
        let filesNow = try await ownFiles()
        let hereNow = await diskStore.personDataHere
        let target = receipt.hereBefore.changed(as: receipt.hereAfter, hereNow)
        let state = receipt.stateBefore.changed(from: receipt.hereBefore, to: target, at: diskStore.clock.now, on: now.mac)
        var marks = receipt.marksBefore
        for (key, mark) in now.statements where mark != receipt.marksAfter[key] { marks[key] = mark }

        var unchanged: [PersonPart] = []
        for part in PersonPart.allCases where await diskStore.isSame(part, as: receipt.filesAfter) { unchanged.append(part) }
        await diskStore.beginTakingOver()
        var historyRollback: StatementsBefore?
        do {
            for part in unchanged { try await diskStore.putBack(part, from: receipt.filesBefore) }
            await readAgain(unchanged)
            _ = try await put(target, over: PersonPart.allCases.filter { !unchanged.contains($0) })
            if unchanged.contains(.alerts) { await showAlerts(await alertsHere(target.alerts)) }
            do {
                historyRollback = try await tradeHistory.database.putBack(receipt.statements)
            } catch {
                throw AnotherMacProblem.history
            }
            try await diskStore.endTakingOver(state, here: target, statements: marks)
        } catch {
            if let historyRollback { _ = try? await tradeHistory.database.putBack(historyRollback) }
            for part in PersonPart.allCases { try? await diskStore.putBack(part, from: filesNow) }
            await diskStore.stopTakingOver(now.state, here: hereNow, statements: now.statements)
            await readAgain(PersonPart.allCases)
            await showWhatWasTaken()
            throw (error as? AnotherMacProblem) ?? (error as? PersonFileProblem).map { .ownFile($0.fileName) } ?? .ownFile(fileName(of: error))
        }
        await showWhatWasTaken()
    }

    private func ownState() async throws(AnotherMacProblem) -> (mac: MacNumber, state: PersonState, statements: [String: Stamped<Bool>]) {
        do {
            return try await diskStore.personState()
        } catch {
            throw .ownFile(error.fileName)
        }
    }

    private func ownFiles() async throws(AnotherMacProblem) -> PersonFiles {
        do {
            return try await diskStore.personFiles()
        } catch {
            throw .ownFile(error.fileName)
        }
    }

    private func fileName(of error: any Error) -> String {
        guard case .ioFailure(let path, _)? = error as? StorageError else { return "Keel" }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    /// Hands `target` to the stores, and gives back what they hold of it.
    private func put(_ target: PersonData, over parts: [PersonPart]) async throws(StorageError) -> PersonData {
        var here = await diskStore.personDataHere
        for part in parts {
            let taken: PersonData
            switch part {
            case .lists: taken = try await watchlistStore.take(target.lists, target.settings)
            case .settings: taken = try await settingsStore.take(target.settings, risks: target.riskPerTrade)
            case .lockStocks: taken = try await lockSymbolList.take(target.lockStocks)
            case .layout: taken = PersonData(settings: try await takeLayout(target.settings))
            case .alerts:
                let alerts = await alertsHere(target.alerts)
                try await diskStore.saveAlertsOfEveryone(alerts)
                await showAlerts(alerts)
                taken = PersonData(alerts: alerts.map { PersonAlert($0.rule, account: $0.account) })
            }
            here = here.taking(part, of: taken)
        }
        return here
    }

    private func readAgain(_ parts: [PersonPart]) async {
        for part in parts {
            switch part {
            case .lists: _ = try? await watchlistStore.load()
            case .settings: _ = try? await settingsStore.load()
            case .lockStocks: _ = try? await lockSymbolList.load()
            case .layout: await readLayoutAgain()
            case .alerts:
                if !hasAlertsOfItsOwn, let rules = try? await keptAlerts(of: shownAccount) { changeAlertEngine { $0.rules = rules } }
            }
        }
    }

    /// At once, as if it had been chosen here.
    private func showWhatWasTaken() async {
        await reloadStoresAfterUndoRedo()
        let lists = Set(watchlists.map(\.id))
        chartsGridState.poppedOutWindows.removeAll { !lists.contains($0.setId) }
        await updateLock { try await $0.state() }
        await tradeHistory.load()
        notifyT16StateChanged()
    }

    // MARK: - Alerts

    /// Those for IB Gateway, in both markets: a file for another Mac neither takes nor brings an alert of the simulated market. While that one
    /// is open, what comes goes only into the file, and is watched from the next start with the Gateway on (`PLAN.md` `H03`).
    private var realAlertsOnShow: [AlertRule] { hasAlertsOfItsOwn ? [] : alertEngineState.rules }

    /// The alerts of all accounts as this Mac can watch them. One on a position that is not here waits in the change book. One that
    /// says the same as before keeps what it has seen; any other begins now, so nothing that happened before makes a sound.
    private func alertsHere(_ alerts: [PersonAlert]) async -> [(account: AccountNumber?, rule: AlertRule)] {
        var known: [String: AlertRule] = [:]
        for alert in (try? await diskStore.alertsOfEveryone()) ?? [] { known[alert.rule.id] = alert.rule }
        for rule in realAlertsOnShow { known[rule.id] = rule }
        let order = Dictionary(realAlertsOnShow.enumerated().map { ($1.id, $0) }) { first, _ in first }
        return alerts.compactMap { alert -> (account: AccountNumber?, rule: AlertRule)? in
            let old = known[alert.id]
            guard let rule = try? alert.rule(replacing: old, position: position(for: alert) ?? old?.subject.position, now: diskStore.clock.now) else { return nil }
            return (alert.account, rule)
        }.sorted { (order[$0.rule.id] ?? .max, $0.rule.id) < (order[$1.rule.id] ?? .max, $1.rule.id) }
    }

    private func position(for alert: PersonAlert) -> Position? {
        guard !hasAlertsOfItsOwn, alert.needsPosition, let account = alert.account, account == shownAccount, let instrument = alert.instrument else { return nil }
        return livePositions.first { PersonAlert.Instrument($0.contract).isSame(as: instrument) }
    }

    /// The alerts of the account on show go to the engine. Those that were not watched a moment ago take their side by the prices of now.
    private func showAlerts(_ alerts: [(account: AccountNumber?, rule: AlertRule)]) async {
        guard !hasAlertsOfItsOwn else { return }
        let watched = Dictionary(alertEngineState.rules.map { ($0.id, $0) }) { first, _ in first }
        let rules = alerts.filter { $0.account == nil || $0.account == shownAccount }.map(\.rule)
        changeAlertEngine { $0.rules = rules }
        for rule in rules where watched[rule.id] != rule {
            if let contract = rule.subject.contract {
                rememberContract(contract)
                await askForQuote(of: contract, inAlert: true)
            }
            let snapshot = makeCurrentAlertMarketSnapshot()
            changeAlertEngine { $0 = $0.takingSide(id: rule.id, snapshot: snapshot) }
            learnDayExtremes(for: rule)
        }
    }

    /// Positions have come: the alerts of another Mac that waited for them are watched from now on.
    func bringWaitingAlerts() async {
        guard !hasAlertsOfItsOwn, shownAccount != nil else { return }
        let known = await diskStore.alertsOnPositions
        let here = Set(alertEngineState.rules.map(\.id))
        let waiting = known.filter { $0.account == shownAccount && !here.contains($0.id) }
        let account = shownAccount
        var came: [AlertRule] = []
        for alert in waiting {
            guard let position = position(for: alert), let rule = try? alert.rule(position: position, now: clock.now) else { continue }
            came.append(rule)
        }
        guard !came.isEmpty, account == shownAccount else { return }
        await showAlerts((alertEngineState.rules + came).map { (account: $0.belongsToAccount ? account : nil, rule: $0) })
        try? await saveAlertRules()
        notifyT16StateChanged()
    }
}
