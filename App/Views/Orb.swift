import SwiftUI
import Foundation

/// Malha paramétrica em duas famílias de curvas. A orientação e a amplitude variam
/// com o turno. O desenho não recebe áudio, apenas um nível normalizado.
struct Orb: View {
    let phase: TurnManager.Phase
    let energy: Double
    let work: WorkKind?
    let still: Bool
    @Environment(\.accessibilityReduceMotion) private var systemQuiet

    var body: some View {
        let quiet = still || systemQuiet || !Palette.style.motion
        #if os(iOS)
        let awake = phase != .idle || work != nil
        let frameRate = awake ? 24.0 : 12.0
        TimelineView(.animation(minimumInterval: 1.0 / frameRate, paused: quiet)) { tick in
            let time = quiet ? 0.0 : tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
            surface(time: time, level: quiet ? 0.0 : energy)
        }.allowsHitTesting(false).accessibilityHidden(true)
        #else
        // Em navegadores sem o compositor nativo, preserva um quadro do mesmo desenho.
        surface(time: quiet ? 0 : 3.7, level: 0).allowsHitTesting(false).accessibilityHidden(true)
        #endif
    }

    private func surface(time: Double, level: Double) -> some View {
        Canvas { context, size in
            let math = LightField(size: size, time: time, energy: level, phase: phase, work: work)
            math.draw(&context)
        }
    }
}

private struct LightField {
    let unit: Double
    let center: CGPoint
    let time: Double
    let level: Double
    let thinking: Bool
    let speaking: Bool
    let cyan: Color
    let blue: Color

    init(size: CGSize, time: Double, energy: Double, phase: TurnManager.Phase, work: WorkKind?) {
        unit = Double(min(size.width, size.height)) / 320
        center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        self.time = time
        level = min(1, max(0, energy))
        thinking = phase == .processing || work != nil
        speaking = phase == .speaking
        cyan = phase == .error ? Palette.warning : phase == .userPaused ? Palette.mint : Palette.style.core.color.opacity(Palette.style.glow)
        blue = phase == .error ? Palette.red : Palette.blue.opacity(Palette.style.glow)
    }

    private func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: center.x + CGFloat(x * unit), y: center.y + CGFloat(y * unit))
    }
    private func polar(_ r: Double, _ a: Double) -> CGPoint { point(r * cos(a), r * sin(a)) }

    private func disc(_ at: CGPoint, radius: Double) -> Path {
        let r = CGFloat(radius * unit)
        return Path(ellipseIn: CGRect(x: at.x-r, y: at.y-r, width: 2*r, height: 2*r))
    }

    private func ring(_ context: inout GraphicsContext, radius: Double, angle: Double, sweep: Double,
                      width: Double, color: Color) {
        var arc = Path()
        arc.addArc(center: center, radius: CGFloat(radius*unit), startAngle: .radians(angle),
                   endAngle: .radians(angle + sweep), clockwise: false)
        context.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: CGFloat(width*unit), lineCap: .round))
    }

    private func halo(_ ctx: inout GraphicsContext, x: Double, y: Double, r: Double, colors: [Color]) {
        let c = point(x, y)
        ctx.fill(disc(c, radius: r), with: .radialGradient(Gradient(colors: colors), center: c,
                                                         startRadius: 0, endRadius: CGFloat(r * unit)))
    }

    func draw(_ ctx: inout GraphicsContext) {
        #if os(iOS)
        let bandCount = 20, samples = 104, particles = 195, dustCount = 148
        #else
        // O visualizador WebAssembly usa uma malha mais leve para deixar a entrada de texto responsiva.
        let bandCount = 16, samples = 84, particles = 104, dustCount = 92
        #endif
        let tau = Double.pi * 2
        let drift = time * (thinking ? 0.64 : 0.085)
        let breath = sin(time * 1.24) * 0.5 + 0.5
        let pulse = 0.965 + 0.024 * breath + 0.055 * level
        halo(&ctx, x: 0, y: 0, r: 159, colors: [blue.opacity(0.14), blue.opacity(0.16), blue.opacity(0.08), .clear])
        halo(&ctx, x: -12, y: -17, r: 122, colors: [cyan.opacity(0.16), blue.opacity(0.06), .clear])

        // Pontos distantes têm posições estáveis, com uma oscilação de brilho lenta.
        var faint = Path()
        var stars = Path()
        for i in 0..<dustCount {
            let k = Double(i)
            let a = k * 2.399963 + 0.005 * time
            let r = 20 + 133 * sqrt((k*0.6418).truncatingRemainder(dividingBy: 1))
            let spot = disc(polar(r, a), radius: 0.45 + 0.38 * ((k*0.335).truncatingRemainder(dividingBy: 1)))
            if i % 6 == 0 { stars.addPath(spot) } else { faint.addPath(spot) }
        }
        ctx.fill(faint, with: .color(Palette.cyan.opacity(0.25)))
        ctx.fill(stars, with: .color(Palette.bright.opacity(0.4 + breath*0.35)))

        // Escala externa, arcos interrompidos e marcas cardeais.
        var scale = Path()
        var indicators = Path()
        for index in 0..<144 {
            let a = Double(index) * tau / 144 + drift*0.25
            let long = index % 12 == 0
            scale.move(to: polar(138, a))
            scale.addLine(to: polar(long ? 144.0 : 140.0, a))
        }
        ctx.stroke(scale, with: .color(cyan.opacity(0.31)), lineWidth: CGFloat(0.75 * unit))
        ctx.stroke(disc(center, radius: 133.0), with: .color(blue.opacity(0.36)), lineWidth: CGFloat(0.8 * unit))
        ctx.stroke(disc(center, radius: 115.5), with: .color(cyan.opacity(0.17)), lineWidth: CGFloat(0.65 * unit))
        for side in 0..<4 {
            let a = Double(side) * .pi / 2
            indicators.move(to: polar(145.5, a)); indicators.addLine(to: polar(153.5, a))
            let b = a + drift + 0.11
            ring(&ctx, radius: 127, angle: b, sweep: 0.79, width: 1.3, color: cyan.opacity(0.60))
            ring(&ctx, radius: 127, angle: b+0.84, sweep: 0.12, width: 1.3, color: cyan.opacity(0.82))
            ring(&ctx, radius: 121, angle: a-drift*0.57, sweep: 0.54, width: 0.9, color: blue.opacity(0.87))
            if side % 2 == 0 {
                let s = a-drift*0.9 + 0.2
                let spot = polar(133, s)
                ctx.fill(disc(spot, radius: 5.6), with: .color(cyan.opacity(0.13)))
                ctx.fill(disc(spot, radius: 2.0), with: .color(Palette.bright))
            }
        }
        ctx.stroke(indicators, with: .color(cyan.opacity(0.86)), lineWidth: CGFloat(unit*1.25))

        // Laços tridimensionais inclinados. O raio muda com a profundidade.
        let axis = time * (thinking ? 0.9 : 0.16)
        let rotation = 0.28 * sin(time * 0.5)
        let ca = cos(rotation), sa = sin(rotation)
        let tones = Gradient(colors: [Palette.blue, cyan, Color(red: 0.60, green: 0.98, blue: 1), cyan, blue])
        let electric = Gradient(colors: [blue, Color(red: 0.16, green: 0.68, blue: 1), cyan, Palette.blue])
        let first: GraphicsContext.Shading = .linearGradient(tones, startPoint: point(-93, -75), endPoint: point(78, 94))
        let second: GraphicsContext.Shading = .linearGradient(electric, startPoint: point(0, 95), endPoint: point(-54, -88))
        let frame = 0.45 * sin(time * 0.54)
        let lift = 8 * level + (speaking ? 4 : 0)
        for family in 0..<2 {
            let dir = family == 0 ? 1.0 : -1.0
            let shade = family == 0 ? first : second
            let twist = axis * dir + Double(family) * 1.48
            for band in 0...bandCount {
                let u = Double(band)/Double(bandCount)
                let w = u - 0.5
                var curve = Path()
                for index in 0...samples {
                    let theta = Double(index) * tau / Double(samples)
                    let wave = sin(3 * theta + twist + w * 3.45)
                    let tide = cos(2 * theta - 1.2 * twist - w * 4.7)
                    let z = sin(2.0 * theta + twist - u * 2.0)
                    let r = (85.0 + wave * (9.0+lift) + tide * 8.0 + w * 15.0) * pulse
                    let x = r * cos(theta) * (1.0 + 0.04*z)
                    let elevation = 0.72 + 0.22*u + frame*0.125
                    let y = r * sin(theta) * elevation + 11.0 * z
                    let aa = family == 0 ? ca : 0.44
                    let bb = family == 0 ? sa : -0.898
                    let p = point(x*aa-y*bb, x*bb+y*aa)
                    if index == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                }
                var layer = ctx
                layer.opacity = 0.28 + 0.58 * pow(abs(w)*2, 3) + 0.09*level
                layer.stroke(curve, with: shade, lineWidth: CGFloat((0.72 + 0.46*abs(w))*unit))
                if band == 0 || band == bandCount {
                    layer.opacity = 0.11
                    layer.stroke(curve, with: shade, lineWidth: CGFloat(3.6*unit))
                }
            }
        }

        // Um véu de partículas percorre a superfície interna.
        var motes = Path()
        for i in 0..<particles {
            let n = Double(i)
            let phi = acos(1 - 2 * (n + 0.5)/Double(particles))
            let a = n * 2.399963 + axis * 1.7
            let depth = sin(phi) * sin(a)
            let r = 78 * pulse * (1.0 + 0.08 * sin(3*a + time*0.5))
            let x = r * sin(phi) * cos(a)
            let y = r * cos(phi)
            motes.addPath(disc(point(x, y), radius: 0.37 + (depth+1) * 0.35))
        }
        ctx.fill(motes, with: .color(cyan.opacity(0.73)))
        halo(&ctx, x: 0, y: 0, r: 57, colors: [cyan.opacity(0.22), blue.opacity(0.18), .clear])
        halo(&ctx, x: 0, y: 0, r: 36, colors: [blue.opacity(0.25), .clear])

        let waveColor = Gradient(colors: [cyan, .white, Color(red: 0.46, green: 0.97, blue: 1)])
        let ink: GraphicsContext.Shading = .linearGradient(waveColor, startPoint: point(-26, -10), endPoint: point(26, 10))
        var voice = Path()
        for i in -4...4 {
            let x = Double(i) * 6.4
            let freq = time * (thinking ? 4.7 : 2.0)
            let envelope = (1.0 - abs(Double(i)) * 0.19)
            let h = [16.0, 9.0, 13.0, 6.0, 2.0][abs(i)]
            let peak = 1.0 + h * (0.92 + 0.19*sin(freq + Double(i)*1.42)) + envelope*level*17
            voice.move(to: point(x,-peak)); voice.addLine(to: point(x,peak))
        }
        var bloom = ctx
        bloom.opacity = 0.18
        bloom.stroke(voice, with: .color(cyan), style: StrokeStyle(lineWidth: CGFloat(6*unit), lineCap: .round))
        ctx.stroke(voice, with: ink, style: StrokeStyle(lineWidth: CGFloat(3.1*unit), lineCap: .round))
    }
}
