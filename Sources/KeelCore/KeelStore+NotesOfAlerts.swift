import Foundation
import KeelDomain
import KeelStorage

extension KeelStore {
    /// An entry of an alert as it is to be read now. It was written when the alert sounded, and the person may have turned the alert on again
    /// or off since: the sentence about that comes from the alert, as the button below it does.
    func asItIsNow(_ item: NotificationItem) -> NotificationItem {
        guard item.kind == .priceAlert, item.id.hasPrefix("alert-"),
              let rule = alertEngineState.rules.first(where: { item.id.hasPrefix("alert-\($0.id)-") && item.id.count == $0.id.count + 15 }) else {
            return item
        }
        let off = " Now off."
        if rule.isEnabled { return item.body.hasSuffix(off) ? item.saying(String(item.body.dropLast(off.count))) : item }
        for next in [". Sounds again after ", ". Can sound again from "] {
            guard let range = item.body.range(of: next, options: .backwards) else { continue }
            return item.saying("\(item.body[..<range.lowerBound]).\(off)")
        }
        return item
    }
}
