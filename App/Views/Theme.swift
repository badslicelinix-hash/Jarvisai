import SwiftUI
import Foundation

enum Palette {
    // Todas as alterações de aparência partem do AssistantStore na thread principal.
    static var style = VisualStyle()
    static let black = Color(red: 0.012, green: 0.028, blue: 0.057)
    static let ground = Color(red: 0.022, green: 0.046, blue: 0.083)
    static let card = Color(red: 0.045, green: 0.082, blue: 0.139)
    static let raised = Color(red: 0.067, green: 0.120, blue: 0.196)
    static let line = Color(red: 0.148, green: 0.227, blue: 0.319)
    static var cyan: Color { style.accent.color }
    static var blue: Color { style.secondary.deep }
    static let bright = Color(red: 0.92, green: 0.97, blue: 1.0)
    static let muted = Color(red: 0.61, green: 0.70, blue: 0.80)
    static var mint: Color { style.success.color }
    static let warning = Color(red: 1.0, green: 0.69, blue: 0.36)
    static let red = Color(red: 1.0, green: 0.47, blue: 0.52)
}

extension TintChoice {
    var color: Color {
        switch self {
        case .cyan: return Color(red: 0.27, green: 0.88, blue: 1)
        case .blue: return Color(red: 0.36, green: 0.68, blue: 1)
        case .violet: return Color(red: 0.76, green: 0.57, blue: 1)
        case .mint: return Color(red: 0.32, green: 0.91, blue: 0.74)
        case .amber: return Color(red: 1, green: 0.75, blue: 0.26)
        case .rose: return Color(red: 1, green: 0.58, blue: 0.77)
        case .white: return Palette.bright
        }
    }
    var deep: Color {
        switch self {
        case .blue: return Color(red: 0.05, green: 0.34, blue: 1)
        case .violet: return Color(red: 0.43, green: 0.09, blue: 1)
        case .rose: return Color(red: 0.90, green: 0.14, blue: 0.59)
        default: return color.opacity(0.78)
        }
    }
}

extension View {
    func panel(radius: CGFloat = 18, color: Color = Palette.card, edge: Color = Palette.line.opacity(0.7)) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(color))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(edge, lineWidth: 0.85).allowsHitTesting(false))
    }

    func formField() -> some View {
        foregroundStyle(Palette.bright)
            .font(.body)
            .padding(.horizontal, 14).padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panel(radius: 14, color: Palette.raised.opacity(0.58))
    }
}

struct Emblem: View {
    var body: some View {
        Canvas { ctx, size in
            let d = min(size.width, size.height)
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            func at(_ r: CGFloat, _ degrees: Double) -> CGPoint {
                let radians = degrees * .pi / 180
                return CGPoint(x: c.x + d*r*CGFloat(cos(radians)), y: c.y + d*r*CGFloat(sin(radians)))
            }
            for index in 0..<3 {
                let a = Double(index) * 120 - 94
                var path = Path()
                path.addArc(center: c, radius: d*0.43, startAngle: .degrees(a),
                            endAngle: .degrees(a + 101), clockwise: false)
                path.addLine(to: at(0.285, a + 119))
                let color = [Palette.cyan, Color(red: 0.13, green: 0.62, blue: 1), Palette.blue][index]
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: d*0.088, lineCap: .round, lineJoin: .round))
            }
            var inner = Path()
            inner.addArc(center: c, radius: d*0.237, startAngle: .degrees(-125), endAngle: .degrees(155), clockwise: false)
            ctx.stroke(inner, with: .color(Palette.bright), style: StrokeStyle(lineWidth: d*0.066, lineCap: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: c.x-d*0.084, y: c.y-d*0.084, width: d*0.168, height: d*0.168)), with: .color(Palette.cyan))
        }.aspectRatio(1, contentMode: .fit).allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct SymbolButton: View {
    let symbol: String
    let label: String
    var tint: Color = Palette.bright
    var filled = true
    let action: () -> Void

    init(_ symbol: String, _ label: String, tint: Color = Palette.bright, filled: Bool = true, action: @escaping () -> Void) {
        self.symbol = symbol; self.label = label; self.tint = tint; self.filled = filled; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(Circle().fill(filled ? Palette.card : .clear))
                .overlay(Circle().stroke(filled ? Palette.line.opacity(0.7) : .clear, lineWidth: 0.8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

struct ActionButton: View {
    let title: String
    var icon: String?
    var primary: Bool
    var dangerous: Bool
    let action: () -> Void

    init(_ title: String, _ icon: String? = nil, primary: Bool = true, dangerous: Bool = false,
         action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.primary = primary; self.dangerous = dangerous; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let icon { Image(systemName: icon) }
                Text(title).multilineTextAlignment(.center)
            }.font(.system(size: 16, weight: .semibold))
                .foregroundStyle(dangerous ? Palette.red : primary ? Palette.black : Palette.bright)
                .frame(maxWidth: .infinity, minHeight: 48)
                .padding(.horizontal, 4)
                .panel(radius: 15, color: dangerous ? Palette.red.opacity(0.10) : primary ? Palette.cyan : Palette.card,
                       edge: dangerous ? Palette.red.opacity(0.42) : primary ? .clear : Palette.line)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased()).font(.system(size: 11, weight: .semibold, design: .monospaced))
            .tracking(1.55).foregroundStyle(Palette.muted)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
    }
}

struct Hint: View {
    let text: String
    var color: Color
    init(_ text: String, color: Color = Palette.muted) { self.text = text; self.color = color }
    var body: some View {
        Text(text).font(.subheadline).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyBlock: View {
    let icon: String
    let title: String
    let detail: String
    init(_ icon: String, _ title: String, _ detail: String) {
        self.icon = icon; self.title = title; self.detail = detail
    }
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 27, weight: .light)).foregroundStyle(Palette.cyan)
                .frame(width: 64, height: 64).background(Circle().fill(Palette.cyan.opacity(0.08)))
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(Palette.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity).padding(.horizontal, 22).padding(.vertical, 27).panel()
    }
}

struct MenuLine: View {
    let icon: String
    let title: String
    var detail: String
    var tint: Color
    let action: () -> Void

    init(_ icon: String, _ title: String, _ detail: String = "", tint: Color = Palette.cyan, action: @escaping () -> Void) {
        self.icon = icon; self.title = title; self.detail = detail; self.action = action; self.tint = tint
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium))
                    .foregroundStyle(tint).frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 12).fill(tint.opacity(0.085)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.bright)
                    if !detail.isEmpty {
                        Text(detail).font(.system(size: 13)).foregroundStyle(Palette.muted).lineLimit(3)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.muted)
            }.multilineTextAlignment(.leading).padding(14).panel().contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityHint(detail)
    }
}

struct TopBar<Trailing: View>: View {
    @ObservedObject var store: AssistantStore
    var title: String
    var trailing: Trailing

    init(_ store: AssistantStore, _ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.store = store; self.title = title; self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 10) {
            SymbolButton("chevron.left", "Voltar", filled: false) { store.back() }
            Text(title).font(.system(size: 23, weight: .semibold, design: .rounded))
                .foregroundStyle(Palette.bright).lineLimit(2).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }.padding(.leading, 6).padding(.trailing, 18).padding(.vertical, 9)
    }
}

struct Page<Content: View>: View {
    @ObservedObject var store: AssistantStore
    let title: String
    let content: Content

    init(_ store: AssistantStore, _ title: String, @ViewBuilder content: () -> Content) {
        self.store = store; self.title = title; self.content = content()
    }
    var body: some View {
        VStack(spacing: 0) {
            TopBar(store, title) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) { content }
                    .frame(maxWidth: 600, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 30)
                    .frame(maxWidth: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
