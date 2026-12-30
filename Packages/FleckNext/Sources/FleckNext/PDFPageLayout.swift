#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

public enum PDFPageLayout: Sendable {
    case letter
    case a4

    public var pageRect: CGRect {
        switch self {
        case .letter: CGRect(x: 0, y: 0, width: 612, height: 792)
        case .a4: CGRect(x: 0, y: 0, width: 210 * 72 / 25.4, height: 297 * 72 / 25.4)
        }
    }

    public var contentRect: CGRect {
        pageRect.insetBy(dx: 36, dy: 36)
    }
}
