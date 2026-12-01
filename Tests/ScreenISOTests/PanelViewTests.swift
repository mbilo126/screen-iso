import SwiftUI
import Testing

@testable import ScreenISO

@Suite("Panel")
@MainActor
struct PanelViewTests {
    @Test("the panel keeps its size when the menu bar window offers none")
    func doesNotCollapse() {
        let hosting = NSHostingController(rootView: PanelView(model: AppModel()))

        let size = hosting.sizeThatFits(in: .zero)

        #expect(size.width == PanelView.width)
        #expect(size.height >= PanelView.idealHeight)
    }
}
