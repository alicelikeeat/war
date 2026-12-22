import SwiftUI

// Liquid Glass 小工具。真实玻璃（实时折射）只给少数几个常驻元素用，其余用"画出来的玻璃"，控制发热。

extension View {
    /// 真实 Liquid Glass（iOS 26 原生）
    func liveGlass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = true) -> some View {
        var g = Glass.regular
        if let t = tint { g = g.tint(t.opacity(0.35)) }
        if interactive { g = g.interactive() }
        return self.glassEffect(g, in: shape)
    }

    /// 画出来的玻璃：静态渐变 + 高光描边，不做实时模糊
    func drawnGlass<S: InsettableShape>(_ shape: S, tint: Color = .white) -> some View {
        self
            .background(
                shape.fill(LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .overlay(
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            )
            .background(shape.fill(Color.black.opacity(0.28)))
    }

    /// 按下时轻轻回弹
    func pressBounce() -> some View { buttonStyle(BounceStyle()) }
}

struct BounceStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.55), value: configuration.isPressed)
    }
}
