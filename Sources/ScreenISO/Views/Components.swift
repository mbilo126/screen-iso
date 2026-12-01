import SwiftUI

struct NoticeLine: View {
    enum Kind {
        case error
        case warning
    }

    let kind: Kind
    let text: String

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        } icon: {
            Image(systemName: symbol)
                .symbolRenderingMode(.multicolor)
        }
        .font(.callout)
    }

    private var symbol: String {
        switch kind {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        }
    }
}
