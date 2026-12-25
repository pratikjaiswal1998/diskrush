import CoreGraphics
import Testing

struct WindowSizeTests {
    private let laptop = CGRect(x: 0, y: 70, width: 1024, height: 545) // Larger Text, with the Dock

    @Test func aBigWindowShrinksToTheFreePart() {
        #expect(WindowSize.fitted(CGRect(x: -100, y: 0, width: 1360, height: 860), in: laptop) == laptop)
    }
    @Test func aWindowThatFitsStaysWhereItIs() {
        let window = CGRect(x: 40, y: 80, width: 900, height: 530)
        #expect(WindowSize.fitted(window, in: laptop) == window)
    }
    @Test func aWindowFromAnotherScreenComesBack() {
        let window = WindowSize.fitted(CGRect(x: 3000, y: -900, width: 860, height: 520), in: laptop)
        #expect(laptop.contains(window) && window.size == CGSize(width: 860, height: 520))
    }
    @Test func theTopStaysVisibleWhereEvenTheSmallestIsTooBig() {
        let tiny = CGRect(x: 0, y: 0, width: 800, height: 400)
        let window = WindowSize.fitted(CGRect(x: 0, y: 0, width: 1360, height: 860), in: tiny)
        #expect(window == CGRect(x: 0, y: -120, width: 860, height: 520))
    }
}
