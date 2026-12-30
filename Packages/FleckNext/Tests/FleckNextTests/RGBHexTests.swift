import FleckNext
import Testing

struct RGBHexTests {
    @Test func normalizesHexColors() {
        #expect(RGBHex("#a1b2C3")?.value == "#A1B2C3")
        #expect(RGBHex("000000")?.value == "#000000")
        #expect(RGBHex("#ffffff")?.value == "#FFFFFF")
    }

    @Test(arguments: ["", "#abc", "#01234567", "#0x2345", "##123456", " 123456", "１２３４５６"])
    func rejectsNonRGBInput(_ input: String) {
        #expect(RGBHex(input) == nil)
    }
}
