import Foundation
import KeelDomain
import KeelWire

/// Takes out of a message what must not stand in a file, before it is encoded again: account numbers, names of people, addresses, notes,
/// headlines, articles, bulletins and what somebody searched for. It works on the decoded message, because in the bytes of the newer form
/// a digit can follow a text directly, and a pattern would eat it.
struct IBMessageCleaner {
    static let hidden = "(hidden)"
    static let gateway = "gateway"

    let log: KeelLog

    // MARK: - Learning

    /// Tells the log every account number a message names, before anything is written about it.
    func learn(from event: IBEvent) {
        switch event {
        case .managedAccounts(let list): list.accounts.forEach(learn)
        case .accountValue(let value):
            learn(value.accountName)
            if value.key == "AccountCode" { learn(value.value) }
        case .accountDataEnd(let end): learn(end.accountName)
        case .portfolioValue(let value): learn(value.accountName)
        case .position(let position): learn(position.account)
        case .positionMulti(let position): learn(position.account)
        case .accountSummary(let row): learn(row.account)
        case .accountUpdateMulti(let value): learn(value.account)
        case .familyCodes(let codes): for code in codes.familyCodes { learn(code.accountId) }
        case .executionDetails(let fill):
            learn(fill.execution.acctNumber)
            fill.execution.submitter.map(learn)
        case .openOrder(let open): learn(from: open.order, open.orderState)
        case .completedOrder(let done): learn(from: done.order, done.orderState)
        default: break
        }
    }

    func learn(from request: IBRequest) {
        switch request {
        case .placeOrder(let place): learn(from: place.order, nil)
        case .exerciseOptions(let exercise):
            learn(exercise.account)
            exercise.customerAccount.map(learn)
        case .reqAcctData(let data): learn(data.acctCode)
        case .reqPositionsMulti(let ask): learn(ask.account)
        case .reqAccountUpdatesMulti(let ask): learn(ask.account)
        case .reqPnL(let ask): learn(ask.account)
        case .reqPnLSingle(let ask): learn(ask.account)
        case .reqExecutions(let ask): ask.filter.acctCode.map(learn)
        default: break
        }
    }

    private func learn(from order: IBWireOrder, _ state: IBWireOrderState?) {
        order.account.map(learn)
        order.submitter.map(learn)
        for part in state?.orderAllocations ?? [] { part.account.map(learn) }
    }

    /// A number has four digits or more; `All` in the place of an account is none.
    private func learn(_ account: String) {
        guard account.utf8.count(where: { $0 >= 0x30 && $0 <= 0x39 }) >= 4 else { return }
        log.learn(.account(account))
    }

    // MARK: - Cleaning

    /// The message without what is private, or `nil` when there is nothing private in it: then its own bytes can be kept.
    func cleaned(_ event: IBEvent) -> IBEvent? {
        let clean: IBEvent
        switch event {
        case .tickPrice, .tickSize, .tickGeneric, .tickString, .tickOptionComputation, .marketDepth, .tickByTick, .pnl, .pnlSingle,
             .historicalData, .historicalDataUpdate, .contractData, .secDefOptParameter, .orderStatus:
            return nil
        case .managedAccounts(var list):
            list.accountsList = list.accountsList.split(separator: ",", omittingEmptySubsequences: false).map { account(String($0)) }
                .joined(separator: ",")
            clean = .managedAccounts(list)
        case .errorMessage(var error):
            error.errorMsg = log.cleaned(error.errorMsg)
            error.advancedOrderRejectJson = error.advancedOrderRejectJson.map(log.cleaned)
            clean = .errorMessage(error)
        case .configResponse(var config):
            config.api = cleaned(config.api)
            clean = .configResponse(config)
        case .openOrder(var open):
            open.order = cleaned(open.order)
            open.orderState = cleaned(open.orderState)
            clean = .openOrder(open)
        case .completedOrder(var done):
            done.order = cleaned(done.order)
            done.orderState = cleaned(done.orderState)
            clean = .completedOrder(done)
        case .executionDetails(var fill):
            fill.execution.acctNumber = account(fill.execution.acctNumber)
            fill.execution.modelCode = person(fill.execution.modelCode)
            fill.execution.submitter = person(fill.execution.submitter)
            fill.execution.orderRef = reference(fill.execution.orderRef)
            clean = .executionDetails(fill)
        case .accountValue(var value):
            value.accountName = account(value.accountName)
            value.value = value.key == "AccountCode" ? account(value.value) : log.cleaned(value.value)
            clean = .accountValue(value)
        case .accountDataEnd(var end):
            end.accountName = account(end.accountName)
            clean = .accountDataEnd(end)
        case .portfolioValue(var value):
            value.accountName = account(value.accountName)
            clean = .portfolioValue(value)
        case .position(var position):
            position.account = account(position.account)
            clean = .position(position)
        case .positionMulti(var position):
            position.account = account(position.account)
            position.modelCode = person(position.modelCode) ?? ""
            clean = .positionMulti(position)
        case .accountSummary(var row):
            row.account = account(row.account)
            row.value = log.cleaned(row.value)
            clean = .accountSummary(row)
        case .accountUpdateMulti(var value):
            value.account = account(value.account)
            value.modelCode = person(value.modelCode) ?? ""
            value.value = log.cleaned(value.value)
            clean = .accountUpdateMulti(value)
        case .familyCodes(var codes):
            for place in codes.familyCodes.indices {
                codes.familyCodes[place].accountId = account(codes.familyCodes[place].accountId)
                codes.familyCodes[place].familyCode = person(codes.familyCodes[place].familyCode) ?? ""
            }
            clean = .familyCodes(codes)
        case .tickNews(var news):
            (news.headline, news.extraData) = (Self.hidden, news.extraData.isEmpty ? "" : Self.hidden)
            clean = .tickNews(news)
        case .historicalNews(var news):
            news.headline = Self.hidden
            clean = .historicalNews(news)
        case .newsArticle(var article):
            article.articleText = Self.hidden
            clean = .newsArticle(article)
        case .newsBulletin(var bulletin):
            bulletin.newsMessage = Self.hidden
            clean = .newsBulletin(bulletin)
        default:
            return nil
        }
        return clean == event ? nil : clean
    }

    func cleaned(_ request: IBRequest) -> IBRequest? {
        let clean: IBRequest
        switch request {
        case .placeOrder(var place):
            place.order = cleaned(place.order)
            clean = .placeOrder(place)
        case .exerciseOptions(var exercise):
            exercise.account = account(exercise.account)
            exercise.customerAccount = person(exercise.customerAccount)
            clean = .exerciseOptions(exercise)
        case .reqMatchingSymbols(var search):
            search.pattern = Self.hidden
            clean = .reqMatchingSymbols(search)
        case .reqAcctData(var data):
            data.acctCode = account(data.acctCode)
            clean = .reqAcctData(data)
        case .reqExecutions(var ask):
            ask.filter.acctCode = ask.filter.acctCode.map(account)
            clean = .reqExecutions(ask)
        case .reqPositionsMulti(var ask):
            (ask.account, ask.modelCode) = (account(ask.account), person(ask.modelCode) ?? "")
            clean = .reqPositionsMulti(ask)
        case .reqAccountUpdatesMulti(var ask):
            (ask.account, ask.modelCode) = (account(ask.account), person(ask.modelCode) ?? "")
            clean = .reqAccountUpdatesMulti(ask)
        case .reqPnL(var ask):
            (ask.account, ask.modelCode) = (account(ask.account), person(ask.modelCode) ?? "")
            clean = .reqPnL(ask)
        case .reqPnLSingle(var ask):
            (ask.account, ask.modelCode) = (account(ask.account), person(ask.modelCode) ?? "")
            clean = .reqPnLSingle(ask)
        case .reqAccountSummary(var ask):
            ask.group = log.cleaned(ask.group)
            clean = .reqAccountSummary(ask)
        case .updateConfig(var config):
            config.api = cleaned(config.api)
            clean = .updateConfig(config)
        default:
            return nil
        }
        return clean == request ? nil : clean
    }

    private func cleaned(_ order: IBWireOrder) -> IBWireOrder {
        var order = order
        order.account = order.account.map(account)
        order.submitter = person(order.submitter)
        order.orderRef = reference(order.orderRef)
        return order
    }

    private func cleaned(_ state: IBWireOrderState) -> IBWireOrderState {
        var state = state
        for place in state.orderAllocations.indices {
            state.orderAllocations[place].account = state.orderAllocations[place].account.map(account)
        }
        state.rejectReason = state.rejectReason.map(log.cleaned)
        state.warningText = state.warningText.map(log.cleaned)
        state.completedStatus = state.completedStatus.map(log.cleaned)
        return state
    }

    private func cleaned(_ api: IBApiConfig?) -> IBApiConfig? {
        var api = api
        if let trusted = api?.settings?.trustedIPs { api?.settings?.trustedIPs = trusted.map { _ in Self.gateway } }
        return api
    }

    private func account(_ text: String) -> String { text.isEmpty ? text : log.cleaned(text) }

    /// Who sent an order, or the model of an adviser: an account number, or the name of a person.
    private func person(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return text }
        let cleaned = log.cleaned(text)
        return cleaned == text ? Self.hidden : cleaned
    }

    private func reference(_ text: String?) -> String? {
        guard let text, !text.isEmpty, !OrderReference.isMadeByKeel(text) else { return text }
        return Self.hidden
    }
}
