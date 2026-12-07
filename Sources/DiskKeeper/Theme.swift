import DiskKeeperCore
import SwiftUI

/// 统一的配色和图标。环形图、图例、列表分类头都从这里取，保证同一类东西到处同色。
enum Theme {
    static let brand = LinearGradient(colors: [Color(hex: 0x4A5BF0), Color(hex: 0x2B23B0)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
    static let sparkle = LinearGradient(colors: [Color(hex: 0xFF8A65), Color(hex: 0xFF4D6D), Color(hex: 0x9A6BFF)],
                                        startPoint: .leading, endPoint: .trailing)

    static func color(_ group: CompositionGroup) -> Color {
        switch group {
        case .developer: Color(hex: 0x9A6BFF)
        case .system: Color(hex: 0x8E8FA6)
        case .appData: Color(hex: 0x4C7DFF)
        case .other: Color(hex: 0xC9A27E)
        case .chat: Color(hex: 0x1FC8A6)
        case .apps: Color(hex: 0x39B0FF)
        case .documents: Color(hex: 0xFFB637)
        case .media: Color(hex: 0xFF5E6D)
        case .caches: Color(hex: 0xFF8A3D)
        }
    }

    static func color(_ category: DiskKeeperCore.Category) -> Color {
        switch category {
        case .systemData: Color(hex: 0x8E8FA6)
        case .chat: Color(hex: 0x1FC8A6)
        case .largeFiles: Color(hex: 0xFFB637)
        case .devices: Color(hex: 0x39B0FF)
        case .projectArtifacts: Color(hex: 0x9A6BFF)
        case .xcode: Color(hex: 0x4C7DFF)
        case .simulators: Color(hex: 0x2BB5C9)
        case .docker: Color(hex: 0x3D8BFF)
        case .packageCaches: Color(hex: 0xFFB637)
        case .systemCaches: Color(hex: 0xFF8A3D)
        }
    }

    static func symbol(_ category: DiskKeeperCore.Category) -> String {
        switch category {
        case .systemData: "gearshape.2.fill"
        case .chat: "bubble.left.and.bubble.right.fill"
        case .largeFiles: "doc.zipper"
        case .devices: "iphone.gen3"
        case .projectArtifacts: "hammer.fill"
        case .xcode: "swift"
        case .simulators: "iphone"
        case .docker: "shippingbox.fill"
        case .packageCaches: "archivebox.fill"
        case .systemCaches: "tray.full.fill"
        }
    }

    static func riskColor(_ risk: Risk) -> Color {
        switch risk {
        case .safe: .green
        case .caution: .orange
        case .danger: .red
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// 彩色圆角方块里放一个白色 SF Symbol，用于分类头 / 卡片。
struct CategoryIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                LinearGradient(colors: [color.opacity(0.85), color], startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// 卡片背景：轻微的材质 + 细边。
struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
}
