import SwiftUI

/// One read-only fact a dialog asks the person to check before confirming.
struct DialogDetail: Equatable, Sendable {
    let label: String
    let value: String
}

/// Holds ↵ and its button while rows that have to scroll have not been scrolled to their end.
@MainActor
@Observable
final class DialogReadGate {
    var isHeld = false
}

/// Labels and values in separate columns, so wrapped text inside a value can never pose as a label.
struct DialogDetailRows: View {
    @Environment(\.metrics) private var metrics
    let caption: String
    let rows: [DialogDetail]
    var maxHeight: CGFloat?
    var readGate: DialogReadGate?

    var body: some View {
        if let maxHeight {
            VStack(alignment: .leading, spacing: metrics.spacing.sm) {
                ScrollView { content }
                    .scrollIndicators(.visible)
                    .onScrollGeometryChange(for: Bool.self) { geometry in
                        geometry.visibleRect.maxY >= geometry.contentSize.height - 2
                    } action: { _, reachedEnd in
                        if reachedEnd { readGate?.isHeld = false }
                    }
                    .frame(height: maxHeight)
                Label(String(localized: "Scroll to see everything before you confirm."), systemImage: "arrow.down")
                    .font(metrics.typography.rowTitle.weight(.semibold))
            }
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.md) {
            Text(caption)
                .foregroundStyle(Theme.Colors.textSecondary)
            Grid(alignment: .topLeading, horizontalSpacing: metrics.spacing.lg, verticalSpacing: metrics.spacing.sm) {
                ForEach(rows.indices, id: \.self) { index in
                    GridRow {
                        Text(rows[index].label)
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .gridColumnAlignment(.trailing)
                        Text(verbatim: rows[index].value)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .font(metrics.typography.rowTitle)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
