import SwiftUI

struct RingSegment: Identifiable, Equatable {
    var id: String
    /// 占整个圆的比例（0…1）。各段之和 ≤ 1，剩下的是可用空间（灰色轨道）。
    var fraction: Double
    var color: Color
}

/// 磁盘构成环形图：分段从 12 点顺时针排列，出现时生长动画；鼠标悬停高亮某段。
struct RingChart<Center: View>: View {
    let segments: [RingSegment]
    var lineWidth: CGFloat = 36
    @Binding var highlighted: String?
    @ViewBuilder var center: () -> Center

    @State private var grown: Double = 0

    private static var gap: Double { 0.0035 }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let ring = side - lineWidth - 16   // 圆环中线所在的直径，留出描边和高亮加粗的空间
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.07), lineWidth: lineWidth)
                    .frame(width: ring, height: ring)
                ForEach(Array(placed.enumerated()), id: \.element.segment.id) { _, item in
                    let isHighlighted = highlighted == item.segment.id
                    Circle()
                        .trim(from: item.start * grown, to: max(item.start, item.end - Self.gap) * grown)
                        .stroke(
                            AngularGradient(colors: [item.segment.color.opacity(0.85), item.segment.color],
                                            center: .center,
                                            startAngle: .degrees(item.start * 360),
                                            endAngle: .degrees(item.end * 360)),
                            style: StrokeStyle(lineWidth: isHighlighted ? lineWidth + 10 : lineWidth, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                        .frame(width: ring, height: ring)
                        .opacity(highlighted == nil || isHighlighted ? 1 : 0.45)
                        .shadow(color: isHighlighted ? item.segment.color.opacity(0.5) : .clear, radius: 10)
                }
                center()
                    .frame(width: ring - lineWidth - 24)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Circle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    highlighted = segment(at: point, in: proxy.size, ring: ring)
                case .ended:
                    highlighted = nil
                }
            }
            .animation(.snappy(duration: 0.25), value: highlighted)
        }
        .onAppear { withAnimation(.spring(duration: 1.4, bounce: 0.15)) { grown = 1 } }
        .onChange(of: segments) { _, _ in
            grown = 0
            withAnimation(.spring(duration: 1.2, bounce: 0.15)) { grown = 1 }
        }
    }

    private var placed: [(segment: RingSegment, start: Double, end: Double)] {
        var cursor = 0.0
        return segments.map { segment in
            defer { cursor += segment.fraction }
            return (segment, cursor, cursor + segment.fraction)
        }
    }

    private func segment(at point: CGPoint, in size: CGSize, ring: CGFloat) -> String? {
        let dx = point.x - size.width / 2
        let dy = point.y - size.height / 2
        let distance = (dx * dx + dy * dy).squareRoot()
        let outer = ring / 2 + lineWidth / 2 + 8
        let inner = ring / 2 - lineWidth / 2 - 4
        guard distance <= outer, distance >= inner else { return nil }
        var angle = atan2(dx, -dy) / (2 * .pi)   // 0 在正上方，顺时针
        if angle < 0 { angle += 1 }
        return placed.first { angle >= $0.start && angle < $0.end }?.segment.id
    }
}
