import Foundation
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

extension KeelStore {
    /// The panel as the user sees it a moment later: everything its open tab asked for has been answered.
    @MainActor
    func settledPeekPanel(
        windowWidth: Double = PeekLayoutGeometry.defaultWindowWidth,
        windowHeight: Double = PeekLayoutGeometry.defaultWindowHeight
    ) async -> PeekPanelViewModel {
        await settlePeek()
        await flushBrokerEvents()
        return peekPanelViewModel(windowWidth: windowWidth, windowHeight: windowHeight)
    }
}
