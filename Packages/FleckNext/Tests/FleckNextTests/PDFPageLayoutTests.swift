import FleckNext
#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif
import Testing

struct PDFPageLayoutTests {
    @Test func usesStandardPageSizes() {
        #expect(PDFPageLayout.letter.pageRect.size == CGSize(width: 612, height: 792))
        let a4 = PDFPageLayout.a4.pageRect
        #expect(abs(a4.width - 595.276) < 0.001)
        #expect(abs(a4.height - 841.890) < 0.001)
    }

    @Test(arguments: [PDFPageLayout.letter, .a4])
    func reservesHalfInchMarginsOnEachSide(_ layout: PDFPageLayout) {
        let page = layout.pageRect
        let content = layout.contentRect
        #expect(page.contains(content))
        #expect(content.minX - page.minX == 36)
        #expect(content.minY - page.minY == 36)
        #expect(page.maxX - content.maxX == 36)
        #expect(page.maxY - content.maxY == 36)
    }
}
