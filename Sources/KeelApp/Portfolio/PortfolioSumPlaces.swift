import AppKit
import KeelUI

/// Where the sums under the positions stand. One that is wider than its column takes the empty space to the left of it, then the one to
/// the right, before it is written smaller (`PLAN.md` `A102`, point 10).
@MainActor
enum PortfolioSumPlaces {
    struct Sum {
        let minX: CGFloat
        let maxX: CGFloat
        let text: String
    }

    static let gap: CGFloat = 6

    static func places(_ sums: [Sum], from left: CGFloat, to right: CGFloat, font: NSFont) -> [(minX: CGFloat, width: CGFloat)] {
        let widths = sums.map { ceil(KeelTypography.measureSingleLine($0.text, font: font).width) + 1 }
        var free = left
        return sums.indices.map { index in
            let sum = sums[index], wanted = widths[index]
            var (minX, maxX) = (sum.minX, sum.maxX)
            if wanted > maxX - minX {
                minX = min(minX, max(free, maxX - wanted))
                let next = index + 1 < sums.count ? max(sums[index + 1].minX, sums[index + 1].maxX - widths[index + 1]) - gap : right
                maxX = max(maxX, min(next, minX + wanted))
            }
            free = maxX + gap
            return (minX, maxX - minX)
        }
    }
}
