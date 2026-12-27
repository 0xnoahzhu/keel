import Foundation
import KeelDomain

/// Why a package, or a place, is not taken. `why` is one word for the log; it names no path and no person.
package struct UpdateRefusal: Error, Sendable, Hashable, CustomStringConvertible {
    package let why: String
    package let kind: ReleaseRefusal

    package init(_ why: String, _ kind: ReleaseRefusal = .notVerified) {
        self.why = why
        self.kind = kind
    }

    package var description: String { why }

    /// A call of the system that failed. A full disk and a missing right have a text of their own on the page About.
    package static func system(_ what: String, _ code: Int32 = errno) -> UpdateRefusal {
        switch code {
        case ENOSPC, EDQUOT: UpdateRefusal("\(what): the disk is full", .noSpace)
        case EACCES, EPERM, EROFS: UpdateRefusal("\(what): not allowed (\(code))", .notAllowed)
        default: UpdateRefusal("\(what): error \(code)")
        }
    }
}
