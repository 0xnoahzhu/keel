import Foundation

/// The room for a figure in the head of Trade: measured for the most digits it has on an ordinary day, so that a size of 12 in place of 9
/// moves nothing (`PLAN.md` `A102`, point 6).
enum HeadFigures {
    /// The room that the two sizes always have, so that no figure after them comes and goes with a tick (`PRF-trade-6`, A122).
    static let widestSizes = "88,888 \u{00D7} 88,888"

    /// Every whole number in `text` with three digits at least, those behind a point as they are.
    static func widest(_ text: String) -> String {
        var result = "", digits = 0, isFraction = false
        func pad() { if digits > 0, !isFraction, digits < 3 { result += String(repeating: "0", count: 3 - digits) } }
        for character in text {
            if character.isNumber {
                digits += 1
                result.append("0")
            } else {
                pad()
                isFraction = character == "." && digits > 0
                digits = 0
                result.append(character)
            }
        }
        pad()
        return result
    }
}
