//  仅在 NEOX_DUO_APIS（Xcode 27 SDK）下存在的 iOS 27 符号，隔离在这里。
import SwiftUI

enum DYLiveCompat {
    static func divisions(_ geo: GeometryProxy) -> [DYLiveDivision] {
        #if NEOX_DUO_APIS
        if #available(iOS 27.1, *) {
            return geo.reservedRegions(kind: .division).map { DYLiveDivision(frame: $0.frame, isActive: $0.isActive) }
        }
        #endif
        return []
    }
    static func activeFrames(_ geo: GeometryProxy) -> [CGRect] {
        #if NEOX_DUO_APIS
        if #available(iOS 27.1, *) {
            return geo.reservedRegions(kind: .division).filter(\.isActive).map(\.frame)
        }
        #endif
        return []
    }
}
