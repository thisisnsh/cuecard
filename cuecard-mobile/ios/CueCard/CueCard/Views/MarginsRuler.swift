import SwiftUI

/// Sets a reader's margins: an outline of where the script or card goes, with
/// a handle on each edge to drag. It covers the reader, so nothing under it
/// scrolls or turns meanwhile.
struct MarginsRuler: View {
    /// The margins as they're saved.
    let area: ReaderArea
    /// The margins while an edge is being dragged.
    @Binding var dragged: ReaderArea?
    let colorScheme: ColorScheme
    /// An edge was let go of: keep its margin.
    let onChange: (ReaderArea, ReaderArea.Edge) -> Void

    /// The margins when the drag under way began.
    @State private var start: ReaderArea?

    private static let touchSize: CGFloat = 44
    private static let handleLength: CGFloat = 40
    /// How far one VoiceOver swipe moves an edge.
    private static let step: CGFloat = 12

    var body: some View {
        let rect = (dragged ?? area).rect
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {}
                .accessibilityHidden(true)

            Rectangle()
                .strokeBorder(AppColors.accent(for: colorScheme).opacity(0.7),
                              style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .allowsHitTesting(false)

            ForEach(ReaderArea.Edge.allCases, id: \.self) { edge in
                handle(for: edge, of: rect)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { dragged = nil }
    }

    private func handle(for edge: ReaderArea.Edge, of rect: CGRect) -> some View {
        let isAcross = edge == .top || edge == .bottom
        let center: CGPoint = switch edge {
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        }

        return Capsule()
            .fill(AppColors.accent(for: colorScheme))
            .frame(width: isAcross ? Self.handleLength : 6, height: isAcross ? 6 : Self.handleLength)
            .frame(width: Self.touchSize, height: Self.touchSize)
            .contentShape(Rectangle())
            .offset(x: center.x - Self.touchSize / 2, y: center.y - Self.touchSize / 2)
            .gesture(
                // Measured on the screen, as the handle moves with the finger.
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = start ?? area
                        self.start = start
                        dragged = start.moving(edge, by: isAcross ? drag.translation.height : drag.translation.width)
                    }
                    .onEnded { _ in
                        if let dragged { onChange(dragged, edge) }
                        dragged = nil
                        start = nil
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(label(for: edge))
            .accessibilityValue(value(for: edge))
            .accessibilityHint("Swipe up or down to change it.")
            .accessibilityAdjustableAction { direction in
                let outward: CGFloat = edge == .top || edge == .left ? 1 : -1
                switch direction {
                case .increment: onChange(area.moving(edge, by: Self.step * outward), edge)
                case .decrement: onChange(area.moving(edge, by: -Self.step * outward), edge)
                @unknown default: break
                }
            }
    }

    private func label(for edge: ReaderArea.Edge) -> Text {
        switch edge {
        case .top: Text("Top Margin")
        case .bottom: Text("Bottom Margin")
        case .left: Text("Left and Right Margins")
        case .right: Text("Left and Right Margins")
        }
    }

    private func value(for edge: ReaderArea.Edge) -> Text {
        let margin = switch edge {
        case .top: area.top
        case .bottom: area.bottom
        case .left, .right: area.side
        }
        return Text("\(Int(margin.rounded())) points")
    }
}

/// The top of a reader while its ruler is open, in place of its own buttons:
/// Reset, what's being set, and Done.
struct MarginsBar: View {
    let title: LocalizedStringKey
    let colorScheme: ColorScheme
    let showingCamera: Bool
    let onReset: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            button("Reset", action: onReset)
            Spacer(minLength: 0)
            Text(title)
                .font(.theme(.headline))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            button("Done", action: onDone)
        }
        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
        .padding(.horizontal, 20)
    }

    private func button(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.theme(.subheadline).weight(.semibold))
                .padding(.horizontal, 16)
                .frame(height: readerButtonSize)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .readerControlSurface(in: Capsule(), camera: showingCamera)
    }
}

/// What to do with the ruler, in the middle of what it outlines.
struct MarginsHint: View {
    let colorScheme: ColorScheme

    var body: some View {
        VStack(spacing: 4) {
            Text("Drag an Edge")
                .font(.theme(.headline))
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            Text("A narrow column near the top keeps your eyes close to the lens.")
                .font(.theme(.footnote))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 280)
        .allowsHitTesting(false)
    }
}

/// Opens the ruler over the reader Settings came up from.
struct MarginsAdjuster {
    let open: () -> Void
}

private struct MarginsAdjusterKey: EnvironmentKey {
    static let defaultValue: MarginsAdjuster? = nil
}

extension EnvironmentValues {
    /// There only in Settings opened from a reader.
    var marginsAdjuster: MarginsAdjuster? {
        get { self[MarginsAdjusterKey.self] }
        set { self[MarginsAdjusterKey.self] = newValue }
    }
}
