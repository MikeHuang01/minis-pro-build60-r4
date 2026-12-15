// A geometry observer reports *changes*, not heartbeats. Before replacing a
// composer, check its actual bounds and give UIKit one layout pass. This policy
// is independent of SwiftUI so the standalone tests run the shipping decisions.
import Foundation
import CoreGraphics

struct ComposerRecovery {
    enum Action: Equatable {
        case stop, requestLayout, remount, exhausted
        case reconcile(CGFloat)
    }

    // The final check verifies a remount. There is no timer or retry after it.
    static let delaysMS: [Double] = [900, 300, 600]
    private(set) var generation: UInt = 0
    private(set) var hostRevision: UInt = 0
    private(set) var suspended = false
    private var attempt = 0
    private var didRemountWhileUnhealthy = false

    mutating func begin(active: Bool) {
        generation &+= 1
        suspended = !active
        attempt = 0
    }

    func accepts(_ token: UInt, host: UInt) -> Bool {
        !suspended && token == generation && host == hostRevision
    }

    static func isVisible(_ rect: CGRect, in bounds: CGRect) -> Bool {
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 1,
              rect.height > 0, rect.height <= bounds.height,
              rect.minX.isFinite, rect.minY.isFinite, rect.intersects(bounds) else { return false }
        let tolerance = rect.width * 0.25
        return rect.minX >= bounds.minX - tolerance && rect.maxX <= bounds.maxX + tolerance
    }

    mutating func next(token: UInt, eligible: Bool, reported: Bool, measured: CGFloat?,
                       protected: Bool) -> Action {
        guard token == generation, !suspended, attempt < Self.delaysMS.count else { return .stop }
        if !eligible || reported {
            if reported { didRemountWhileUnhealthy = false }
            attempt = Self.delaysMS.count
            return .stop
        }
        if let height = measured, height.isFinite, height > 0 {
            didRemountWhileUnhealthy = false
            attempt = Self.delaysMS.count
            return .reconcile(height)
        }
        if attempt == 0 {
            attempt = 1
            return .requestLayout
        }
        if attempt == 1, !protected, !didRemountWhileUnhealthy {
            attempt = 2
            didRemountWhileUnhealthy = true
            hostRevision &+= 1
            return .remount
        }
        attempt = Self.delaysMS.count
        return .exhausted
    }
}
