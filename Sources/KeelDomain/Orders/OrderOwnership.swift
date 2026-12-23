import Foundation

extension Order {
    /// Whether Keel itself placed this working order, and so can change it and cancel it alone.
    ///
    /// IBKR names an order by the number of the program that placed it and by the number that program gave it. Orders of TWS and of
    /// IBKR Mobile can come with client number 0, which is Keel's own number too when it connects as 0; the order number 0 gives them
    /// away, because no order of an API client has it. Finished orders are told apart by `permId`: after the Gateway's restart they
    /// have neither number.
    public func isPlacedByKeel(clientId ownClientId: Int) -> Bool {
        clientId == ownClientId && orderId != 0
    }
}
