import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A181: "Add Stop Keeps the Way Back" — core behavior tests for `openCustomPeekOrderDraft`
/// (both callers: `.addProtectiveStop` without a held position and title-only rejected-stop
/// notifications via `executeNotificationPrimaryAction`).
@Suite("A181: add stop keeps the way back (core)")
@MainActor
struct AddStopKeepsTheWayBackA181CoreTests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func withStore(
        language: AppLanguageChoice = .english,
        sizeMode: OrderSizeMode = .shares,
        _ body: @MainActor (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        var settings = KeelSettings(language: language)
        settings.defaultQuantityMode = sizeMode
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            broker: broker,
            initialSettings: settings
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        try await body(store, broker, clock)
        await store.shutdown()
    }

    private func expectedDiscardedText(for contract: Contract, in store: KeelStore) -> String {
        let label = store.tradingPhrases.contractLabel(contract)
        switch store.localizer.language {
        case .english:
            return "Discarded the \(label) draft."
        case .simplifiedChinese:
            // Discarded the %@ draft.
            return "\u{5DF2}\u{4E22}\u{5F03} \(label) \u{8349}\u{7A3F}\u{3002}"
        }
    }

    private func expectedUndoDiscardLabel(in store: KeelStore) -> String {
        switch store.localizer.language {
        case .english:
            return "Discard Draft"
        case .simplifiedChinese:
            // Discard Draft
            return "\u{4E22}\u{5F03}\u{8349}\u{7A3F}"
        }
    }

    private func appendTitleOnlyRejectedStop(
        id: String,
        symbol: String,
        side: OrderSide = .sell,
        quantity: Int,
        stopPrice: Double,
        in store: KeelStore,
        clock: TestClock
    ) async throws {
        let account = try #require(store.shownAccount)
        let sideWord = side == .buy ? "Buy" : "Sell"
        let priceText = String(format: "%.2f", stopPrice)
        let item = NotificationItem(
            id: id,
            timestamp: clock.now,
            kind: .reject,
            symbol: symbol,
            title: "Order rejected \u{00B7} \(sideWord) \(quantity) \(symbol) stop \(priceText)",
            body: "IBKR: the stop price was refused.",
            destination: "ticketStop",
            actionLabel: "Fix and send again",
            needsAction: true,
            isUnread: true
        )
        try await store.notificationStore.append(item, of: .account(account), asOf: clock.now)
        await store.refreshT17NotificationsAndUndo()
    }

    private func makeCustomDraft(
        contract: Contract,
        side: OrderSide,
        orderType: String,
        sizeMode: OrderSizeMode,
        quantity: Int,
        dollarAmount: Double? = nil,
        riskDollars: Double? = 500,
        limitPrice: Double?,
        stopPrice: Double? = nil,
        hasBracket: Bool,
        bracketStopPrice: Double?,
        bracketTargetPrice: Double?,
        tradingHours: TradingHoursChoice,
        tif: TimeInForce
    ) -> OrderDraft {
        OrderDraft(
            contract: contract,
            side: side,
            orderType: orderType,
            sizeMode: sizeMode,
            quantity: quantity,
            dollarAmount: dollarAmount,
            riskDollars: riskDollars,
            limitPrice: limitPrice,
            stopPrice: stopPrice,
            hasBracket: hasBracket,
            bracketStopPrice: bracketStopPrice,
            bracketTargetPrice: bracketTargetPrice,
            tif: tif,
            tradingHours: tradingHours,
            isTouched: true
        )
    }

    private func expectAllFieldsEqual(
        _ actual: OrderDraft?,
        _ expected: OrderDraft,
        context: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(actual?.contract.id == expected.contract.id, "\(context): contract", sourceLocation: sourceLocation)
        #expect(actual?.side == expected.side, "\(context): side", sourceLocation: sourceLocation)
        #expect(actual?.orderType == expected.orderType, "\(context): orderType", sourceLocation: sourceLocation)
        #expect(actual?.sizeMode == expected.sizeMode, "\(context): sizeMode", sourceLocation: sourceLocation)
        #expect(actual?.quantity == expected.quantity, "\(context): quantity", sourceLocation: sourceLocation)
        #expect(actual?.dollarAmount == expected.dollarAmount, "\(context): dollarAmount", sourceLocation: sourceLocation)
        #expect(actual?.riskDollars == expected.riskDollars, "\(context): riskDollars", sourceLocation: sourceLocation)
        #expect(actual?.limitPrice == expected.limitPrice, "\(context): limitPrice", sourceLocation: sourceLocation)
        #expect(actual?.stopPrice == expected.stopPrice, "\(context): stopPrice", sourceLocation: sourceLocation)
        #expect(actual?.hasBracket == expected.hasBracket, "\(context): hasBracket", sourceLocation: sourceLocation)
        #expect(actual?.bracketStopPrice == expected.bracketStopPrice, "\(context): bracketStopPrice", sourceLocation: sourceLocation)
        #expect(actual?.bracketTargetPrice == expected.bracketTargetPrice, "\(context): bracketTargetPrice", sourceLocation: sourceLocation)
        #expect(actual?.tradingHours == expected.tradingHours, "\(context): tradingHours", sourceLocation: sourceLocation)
        #expect(actual?.tif == expected.tif, "\(context): tif", sourceLocation: sourceLocation)
        #expect(actual?.isTouched == expected.isTouched, "\(context): isTouched", sourceLocation: sourceLocation)
    }

    // MARK: - Rules 1 & 2: Caller 1 (.addProtectiveStop without position), parked & open, every field, Undo/Redo, EN & ZH

    @Test("A181: Add Stop without position records discard for parked and open drafts across all fields and size modes", arguments: languages)
    func addStopWithoutPositionParkedAndOpenAllFields(_ language: AppLanguageChoice) async throws {
        try await withStore(language: language) { store, _, _ in
            let amzn = try #require(store.equityOrIndexContract(forSymbol: "AMZN"))
            #expect(!store.effectivePositions.contains { $0.contract.symbol == "AMZN" && $0.contract.kind != .option })

            // Case 1: Parked touched draft in `.shares` mode with bracket, extended hours, GTC.
            let parkedShares = makeCustomDraft(
                contract: amzn,
                side: .buy,
                orderType: "LMT",
                sizeMode: .shares,
                quantity: 250,
                limitPrice: 215.00,
                hasBracket: true,
                bracketStopPrice: 210.00,
                bracketTargetPrice: 230.00,
                tradingHours: .extended,
                tif: .gtc
            )
            #expect(await store.openOrderTicket(draft: parkedShares, reviews: false))
            await store.closeOrderWindow()
            #expect(store.parkedOrderDraftsByKey[amzn.id] == parkedShares)

            let undoBefore1 = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00)))
            let stop1 = try #require(store.activeOrderDraft)
            #expect(stop1.orderType == "STP")
            #expect(stop1.side == .sell)
            #expect(stop1.quantity == 80)
            #expect(stop1.stopPrice == 212.00)
            #expect(stop1.tif == .gtc)
            #expect(store.parkedOrderDraftsByKey[amzn.id] == nil)
            #expect(store.undoSnapshot.undoEntries.count == undoBefore1 + 1)

            let expectedNote = expectedDiscardedText(for: amzn, in: store)
            let expectedLabel = expectedUndoDiscardLabel(in: store)
            let note1 = try #require(store.undoSnapshot.note(for: KeelStore.draftNotes))
            #expect(note1.text == expectedNote)
            #expect(note1.undoLabel == expectedLabel)
            #expect(store.draftNote(forContractId: amzn.id)?.text == expectedNote)

            // Undo while window is open restores every field; Redo restores the stop draft.
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.activeOrderDraft, parkedShares, context: "parked shares undo (open)")
            #expect(await store.performRedo())
            expectAllFieldsEqual(store.activeOrderDraft, stop1, context: "parked shares redo (open)")

            // Close the order window, then Undo and Redo while closed.
            await store.closeOrderWindow()
            #expect(store.activeOrderDraft == nil)
            // Nothing was changed in the stop that Keel filled in: it is no draft (`A212`). Undo and Redo go on as before.
            #expect(store.parkedOrderDraftsByKey[amzn.id] == nil)
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.parkedOrderDraftsByKey[amzn.id], parkedShares, context: "parked shares undo (closed)")
            #expect(await store.performRedo())
            expectAllFieldsEqual(store.parkedOrderDraftsByKey[amzn.id], stop1, context: "parked shares redo (closed)")

            // Case 2: Open touched draft in `.dollars` mode replaced directly while open.
            let openDollars = makeCustomDraft(
                contract: amzn,
                side: .buy,
                orderType: "LMT",
                sizeMode: .dollars,
                quantity: 58,
                dollarAmount: 12_500,
                limitPrice: 214.50,
                hasBracket: true,
                bracketStopPrice: 209.00,
                bracketTargetPrice: 229.00,
                tradingHours: .regular,
                tif: .day
            )
            #expect(await store.openOrderTicket(draft: openDollars, reviews: false))
            #expect(store.activeOrderDraft == openDollars)
            let undoBefore2 = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 60, stopPrice: 211.00)))
            let stop2 = try #require(store.activeOrderDraft)
            #expect(stop2.orderType == "STP" && stop2.quantity == 60 && stop2.stopPrice == 211.00)
            #expect(store.undoSnapshot.undoEntries.count == undoBefore2 + 1)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == expectedNote)
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.activeOrderDraft, openDollars, context: "open dollars undo")
            #expect(await store.performRedo())
            expectAllFieldsEqual(store.activeOrderDraft, stop2, context: "open dollars redo")

            // Case 3: Open touched Stop Limit draft in `.riskDollars` mode.
            let openRisk = makeCustomDraft(
                contract: amzn,
                side: .sell,
                orderType: "STP LMT",
                sizeMode: .riskDollars,
                quantity: 150,
                riskDollars: 750,
                limitPrice: 212.50,
                stopPrice: 213.00,
                hasBracket: true,
                bracketStopPrice: 218.00,
                bracketTargetPrice: 202.00,
                tradingHours: .regular,
                tif: .gtc
            )
            #expect(await store.openOrderTicket(draft: openRisk, reviews: false))
            let undoBefore3 = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .buy, quantity: 45, stopPrice: 219.00)))
            let stop3 = try #require(store.activeOrderDraft)
            #expect(stop3.orderType == "STP" && stop3.side == .buy && stop3.quantity == 45 && stop3.stopPrice == 219.00)
            #expect(store.undoSnapshot.undoEntries.count == undoBefore3 + 1)
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.activeOrderDraft, openRisk, context: "open riskDollars undo")
            #expect(await store.performRedo())
            expectAllFieldsEqual(store.activeOrderDraft, stop3, context: "open riskDollars redo")
        }
    }

    // MARK: - Rules 1 & 2: Caller 2 (title-only refused stop notification), parked & open, EN & ZH

    @Test("A181: refused stop notification primary action records discard for parked and open drafts", arguments: languages)
    func refusedStopNotificationParkedAndOpen(_ language: AppLanguageChoice) async throws {
        try await withStore(language: language) { store, _, clock in
            let amzn = try #require(store.equityOrIndexContract(forSymbol: "AMZN"))
            let aapl = try #require(store.equityOrIndexContract(forSymbol: "AAPL"))
            try await appendTitleOnlyRejectedStop(
                id: "rej-amzn-1", symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00, in: store, clock: clock
            )

            // Parked AMZN draft replaced by AMZN title-only rejected stop notification.
            let amznOriginal = makeCustomDraft(
                contract: amzn,
                side: .buy,
                orderType: "LMT",
                sizeMode: .shares,
                quantity: 140,
                limitPrice: 215.25,
                hasBracket: true,
                bracketStopPrice: 209.50,
                bracketTargetPrice: 228.00,
                tradingHours: .extended,
                tif: .gtc
            )
            #expect(await store.openOrderTicket(draft: amznOriginal, reviews: false))
            await store.closeOrderWindow()

            let undoBeforeAmzn = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.notificationPrimary(notificationId: "rej-amzn-1")))
            let amznStop = try #require(store.activeOrderDraft)
            #expect(amznStop.orderType == "STP" && amznStop.side == .sell && amznStop.quantity == 80 && amznStop.stopPrice == 212.00)
            #expect(store.undoSnapshot.undoEntries.count == undoBeforeAmzn + 1)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == expectedDiscardedText(for: amzn, in: store))
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes)?.undoLabel == expectedUndoDiscardLabel(in: store))
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.activeOrderDraft, amznOriginal, context: "caller2 parked AMZN undo")
            #expect(await store.performRedo())
            expectAllFieldsEqual(store.activeOrderDraft, amznStop, context: "caller2 parked AMZN redo")

            // Close and verify Undo/Redo with window closed too.
            await store.closeOrderWindow()
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.parkedOrderDraftsByKey[amzn.id], amznOriginal, context: "caller2 closed AMZN undo")
            #expect(await store.performRedo())
            expectAllFieldsEqual(store.parkedOrderDraftsByKey[amzn.id], amznStop, context: "caller2 closed AMZN redo")

            // Open AAPL draft replaced by canonical rejected stop notification ("n1": Sell 50 AAPL stop 220.00).
            let aaplOriginal = makeCustomDraft(
                contract: aapl,
                side: .buy,
                orderType: "LMT",
                sizeMode: .dollars,
                quantity: 45,
                dollarAmount: 10_000,
                limitPrice: 217.50,
                hasBracket: true,
                bracketStopPrice: 211.00,
                bracketTargetPrice: 231.00,
                tradingHours: .regular,
                tif: .day
            )
            #expect(await store.openOrderTicket(draft: aaplOriginal, reviews: false))
            let undoBeforeAapl = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.notificationPrimary(notificationId: "n1")))
            let aaplStop = try #require(store.activeOrderDraft)
            #expect(aaplStop.orderType == "STP" && aaplStop.side == .sell && aaplStop.quantity == 50 && aaplStop.stopPrice == 220.00)
            #expect(store.undoSnapshot.undoEntries.count == undoBeforeAapl + 1)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == expectedDiscardedText(for: aapl, in: store))
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.activeOrderDraft, aaplOriginal, context: "caller2 open AAPL undo")
            #expect(await store.performRedo())
            expectAllFieldsEqual(store.activeOrderDraft, aaplStop, context: "caller2 open AAPL redo")
        }
    }

    // MARK: - Rule 2: Another stock's draft is kept and never named as discarded

    @Test("A181: draft of another stock (parked or open) is kept and not named as discarded")
    func anotherStockDraftIsKept() async throws {
        try await withStore { store, _, clock in
            let msft = try #require(store.equityOrIndexContract(forSymbol: "MSFT"))
            let amzn = try #require(store.equityOrIndexContract(forSymbol: "AMZN"))
            try await appendTitleOnlyRejectedStop(
                id: "rej-amzn-other", symbol: "AMZN", side: .sell, quantity: 70, stopPrice: 210.00, in: store, clock: clock
            )

            let msftDraft = makeCustomDraft(
                contract: msft,
                side: .buy,
                orderType: "LMT",
                sizeMode: .shares,
                quantity: 120,
                limitPrice: 445.00,
                hasBracket: true,
                bracketStopPrice: 435.00,
                bracketTargetPrice: 465.00,
                tradingHours: .extended,
                tif: .gtc
            )
            // MSFT draft is OPEN; AMZN has no draft.
            #expect(await store.openOrderTicket(draft: msftDraft, reviews: false))
            let undoBefore1 = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00)))
            #expect(store.activeOrderDraft?.contract.id == amzn.id)
            expectAllFieldsEqual(store.parkedOrderDraftsByKey[msft.id], msftDraft, context: "MSFT parked when AMZN Add Stop opened")
            #expect(store.undoSnapshot.undoEntries.count == undoBefore1)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes) == nil)

            // Remove AMZN draft and verify Caller 2 with parked MSFT draft also leaves MSFT alone and records nothing.
            store.closeOrderWindowParkingDraft()
            store.parkOrderDraft(nil, key: amzn.id)
            let undoBefore2 = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.notificationPrimary(notificationId: "rej-amzn-other")))
            #expect(store.activeOrderDraft?.contract.id == amzn.id)
            expectAllFieldsEqual(store.parkedOrderDraftsByKey[msft.id], msftDraft, context: "MSFT stays parked on Caller 2")
            #expect(store.undoSnapshot.undoEntries.count == undoBefore2)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes) == nil)

            // Now MSFT is OPEN and AMZN has a parked draft: Add Stop on AMZN parks MSFT and discards ONLY AMZN.
            let amznDraft = makeCustomDraft(
                contract: amzn,
                side: .buy,
                orderType: "LMT",
                sizeMode: .shares,
                quantity: 90,
                limitPrice: 214.00,
                hasBracket: false,
                bracketStopPrice: nil,
                bracketTargetPrice: nil,
                tradingHours: .regular,
                tif: .day
            )
            store.closeOrderWindowParkingDraft()
            store.parkOrderDraft(amznDraft, key: amzn.id)
            #expect(await store.openOrderTicket(for: msft, side: .buy))
            #expect(store.activeOrderDraft == msftDraft)
            let undoBefore3 = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00)))
            expectAllFieldsEqual(store.parkedOrderDraftsByKey[msft.id], msftDraft, context: "MSFT parked safely when AMZN replaced")
            #expect(store.undoSnapshot.undoEntries.count == undoBefore3 + 1)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == expectedDiscardedText(for: amzn, in: store))
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.activeOrderDraft, amznDraft, context: "Undo restores AMZN without disturbing MSFT")
            expectAllFieldsEqual(store.parkedOrderDraftsByKey[msft.id], msftDraft, context: "MSFT still parked after AMZN Undo")
        }
    }

    // MARK: - Rule 3: Untouched draft or equal draft leaves no note and no undo step

    @Test("A181: untouched draft or equal draft leaves no note and no undo step for both callers")
    func untouchedOrEqualDraftLeavesNothing() async throws {
        try await withStore { store, _, clock in
            let amzn = try #require(store.equityOrIndexContract(forSymbol: "AMZN"))
            try await appendTitleOnlyRejectedStop(
                id: "rej-amzn-eq", symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00, in: store, clock: clock
            )

            // 1. Open untouched AMZN draft replaced by Caller 1 -> no note, no undo step.
            #expect(store.openOrderTicket(symbol: "AMZN", side: .buy))
            #expect(store.activeOrderDraft?.isTouched == false)
            let undoBefore1 = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00)))
            #expect(store.activeOrderDraft?.orderType == "STP" && store.activeOrderDraft?.quantity == 80)
            #expect(store.undoSnapshot.undoEntries.count == undoBefore1)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes) == nil)

            // 2. Open draft EQUAL to the new stop -> Caller 1 leaves no note and no undo step.
            let undoBefore2 = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00)))
            #expect(store.undoSnapshot.undoEntries.count == undoBefore2)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes) == nil)

            // 3. Parked draft EQUAL to the new stop -> Caller 2 leaves no note and no undo step.
            let stop = try #require(store.activeOrderDraft)
            store.closeOrderWindowParkingDraft()
            #expect(store.parkedOrderDraftsByKey[amzn.id] == nil)
            store.parkOrderDraft(stop, key: amzn.id)
            #expect(store.parkedOrderDraftsByKey[amzn.id]?.stopPrice == 212.00)
            let undoBefore3 = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.notificationPrimary(notificationId: "rej-amzn-eq")))
            #expect(store.undoSnapshot.undoEntries.count == undoBefore3)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes) == nil)

            // 4. Open untouched AMZN draft replaced by Caller 2 -> no note, no undo step.
            store.closeOrderWindowParkingDraft()
            store.parkOrderDraft(nil, key: amzn.id)
            #expect(store.openOrderTicket(symbol: "AMZN", side: .buy))
            #expect(store.activeOrderDraft?.isTouched == false)
            let undoBefore4 = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.notificationPrimary(notificationId: "rej-amzn-eq")))
            #expect(store.undoSnapshot.undoEntries.count == undoBefore4)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes) == nil)
        }
    }

    // MARK: - Rule 4: When the gate refuses, nothing is replaced and nothing recorded

    @Test("A181: gate refusal (replay, read-only, offline, locked, index) replaces nothing and records nothing")
    func gateRefusalReplacesNothing() async throws {
        try await withStore { store, _, clock in
            let amzn = try #require(store.equityOrIndexContract(forSymbol: "AMZN"))
            try await appendTitleOnlyRejectedStop(
                id: "rej-amzn-gate", symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00, in: store, clock: clock
            )
            let original = makeCustomDraft(
                contract: amzn,
                side: .buy,
                orderType: "LMT",
                sizeMode: .shares,
                quantity: 200,
                limitPrice: 215.00,
                hasBracket: true,
                bracketStopPrice: 210.00,
                bracketTargetPrice: 228.00,
                tradingHours: .regular,
                tif: .gtc
            )
            #expect(await store.openOrderTicket(draft: original, reviews: false))
            await store.closeOrderWindow()

            @MainActor func assertBlocked(_ reason: String) async {
                let undoBefore = store.undoSnapshot.undoEntries.count
                #expect(await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00)) == false, "\(reason): caller 1")
                #expect(store.activeOrderDraft == nil, "\(reason): caller 1 opened nothing")
                #expect(store.parkedOrderDraftsByKey[amzn.id] == original, "\(reason): caller 1 kept parked draft")
                #expect(store.undoSnapshot.undoEntries.count == undoBefore, "\(reason): caller 1 recorded nothing")

                #expect(await store.executePeekCommand(.notificationPrimary(notificationId: "rej-amzn-gate")) == false, "\(reason): caller 2")
                #expect(store.activeOrderDraft == nil, "\(reason): caller 2 opened nothing")
                #expect(store.parkedOrderDraftsByKey[amzn.id] == original, "\(reason): caller 2 kept parked draft")
                #expect(store.undoSnapshot.undoEntries.count == undoBefore, "\(reason): caller 2 recorded nothing")
            }

            // 1. Replay mode
            #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 720))
            await assertBlocked("replay")
            #expect(store.returnToLive())

            // 2. Read-only API
            await store.setSimulatedReadOnly(true)
            await assertBlocked("read-only")
            await store.setSimulatedReadOnly(false)

            // 3. Disconnected
            await store.setSimulatedConnection(up: false)
            await assertBlocked("disconnected")
            await store.setSimulatedConnection(up: true)

            // 4. Locked
            await store.lockWorkspace()
            await assertBlocked("locked")
            _ = await store.enterLockPINText("123456")

            // 5. Index symbol (SPX) leaves AMZN open draft untouched and records nothing
            #expect(await store.openOrderTicket(draft: original, reviews: false))
            let undoBeforeIndex = store.undoSnapshot.undoEntries.count
            #expect(await store.executePeekCommand(.addProtectiveStop(symbol: "SPX", side: .sell, quantity: 10, stopPrice: 5900.00)) == false)
            #expect(store.activeOrderDraft == original)
            #expect(store.undoSnapshot.undoEntries.count == undoBeforeIndex)
        }
    }

    // MARK: - Rule 5: Given twice quickly (sequential, concurrent, identical, and two stocks)

    @Test("A181: given twice quickly records in exact order and Undo steps back cleanly without mixing drafts")
    func twiceQuicklyOrderedStepByStep() async throws {
        try await withStore { store, _, _ in
            let amzn = try #require(store.equityOrIndexContract(forSymbol: "AMZN"))
            let msft = try #require(store.equityOrIndexContract(forSymbol: "MSFT"))
            let first = makeCustomDraft(
                contract: amzn,
                side: .buy,
                orderType: "LMT",
                sizeMode: .shares,
                quantity: 250,
                limitPrice: 215.00,
                hasBracket: true,
                bracketStopPrice: 210.00,
                bracketTargetPrice: 230.00,
                tradingHours: .extended,
                tif: .gtc
            )
            #expect(await store.openOrderTicket(draft: first, reviews: false))
            await store.closeOrderWindow()

            // 1. Two distinct stops fired concurrently back-to-back on AMZN.
            let undoBefore = store.undoSnapshot.undoEntries.count
            let t1 = Task { @MainActor in
                await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00))
            }
            let t2 = Task { @MainActor in
                await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 60, stopPrice: 208.00))
            }
            let (r1, r2) = await (t1.value, t2.value)
            #expect(r1 && r2)
            let third = try #require(store.activeOrderDraft)
            #expect(third.orderType == "STP" && third.quantity == 60 && third.stopPrice == 208.00)
            #expect(store.undoSnapshot.undoEntries.count == undoBefore + 2)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == expectedDiscardedText(for: amzn, in: store))

            // Undo step 1 -> exact second stop (80 @ 212.00); Undo step 2 -> exact first draft (Buy 250 LMT 215).
            #expect(await store.performUndo())
            let restoredSecond = try #require(store.activeOrderDraft)
            #expect(restoredSecond.orderType == "STP" && restoredSecond.side == .sell && restoredSecond.quantity == 80 && restoredSecond.stopPrice == 212.00 && !restoredSecond.hasBracket)
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.activeOrderDraft, first, context: "second undo restores exact first draft")

            // Redo step 1 -> second stop; Redo step 2 -> third stop.
            #expect(await store.performRedo())
            #expect(store.activeOrderDraft == restoredSecond)
            #expect(await store.performRedo())
            #expect(store.activeOrderDraft == third)

            // Same step-by-step Undo with the order window closed.
            await store.closeOrderWindow()
            #expect(await store.performUndo())
            #expect(store.parkedOrderDraftsByKey[amzn.id] == restoredSecond)
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.parkedOrderDraftsByKey[amzn.id], first, context: "closed double undo restores first draft")

            // 2. Identical stop fired twice quickly concurrently -> only ONE undo step.
            let undoBeforeDup = store.undoSnapshot.undoEntries.count
            let d1 = Task { @MainActor in
                await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00))
            }
            let d2 = Task { @MainActor in
                await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 80, stopPrice: 212.00))
            }
            let (dr1, dr2) = await (d1.value, d2.value)
            #expect(dr1 && dr2)
            #expect(store.undoSnapshot.undoEntries.count == undoBeforeDup + 1)
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.activeOrderDraft, first, context: "identical twice quickly undoes cleanly to first")

            // 3. Two stocks fired quickly concurrently (AMZN then MSFT): MSFT note wins, Undo steps MSFT then parked AMZN.
            let msftFirst = makeCustomDraft(
                contract: msft,
                side: .buy,
                orderType: "LMT",
                sizeMode: .shares,
                quantity: 110,
                limitPrice: 440.00,
                hasBracket: false,
                bracketStopPrice: nil,
                bracketTargetPrice: nil,
                tradingHours: .regular,
                tif: .day
            )
            store.closeOrderWindowParkingDraft()
            store.parkOrderDraft(msftFirst, key: msft.id)
            let undoBeforeTwoStocks = store.undoSnapshot.undoEntries.count
            let s1 = Task { @MainActor in
                await store.executePeekCommand(.addProtectiveStop(symbol: "AMZN", side: .sell, quantity: 75, stopPrice: 211.00))
            }
            let s2 = Task { @MainActor in
                await store.executePeekCommand(.addProtectiveStop(symbol: "MSFT", side: .sell, quantity: 55, stopPrice: 432.00))
            }
            let (sr1, sr2) = await (s1.value, s2.value)
            #expect(sr1 && sr2)
            #expect(store.activeOrderDraft?.contract.id == msft.id)
            #expect(store.undoSnapshot.undoEntries.count == undoBeforeTwoStocks + 2)
            #expect(store.undoSnapshot.note(for: KeelStore.draftNotes)?.text == expectedDiscardedText(for: msft, in: store))
            #expect(store.draftNote(forContractId: msft.id)?.text == expectedDiscardedText(for: msft, in: store))
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.activeOrderDraft, msftFirst, context: "first undo restores open MSFT")
            #expect(await store.performUndo())
            expectAllFieldsEqual(store.parkedOrderDraftsByKey[amzn.id], first, context: "second undo restores parked AMZN")
        }
    }
}
