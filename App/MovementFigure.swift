import SwiftUI

struct MovementDiagram: Decodable {
    typealias Pose = [String: [CGPoint]]
    let frames: [Pose]
    let moving: Set<String>
    let reach: [String]?
    let walking: Bool?
    let facing: CGPoint
    let floor: CGFloat
    let arrow: [CGPoint]

    func draw(in c: CGContext, size: CGSize, phase: Double, cycle: Double, ghost: Bool, dark: Bool) {
        let scale = min(size.width / 150, size.height / 100)
        c.translateBy(x: (size.width - 150 * scale) / 2, y: (size.height - 100 * scale) / 2)
        c.scaleBy(x: scale, y: scale)
        let ink = CGColor(gray: dark ? 0.88 : 0.24, alpha: 1)
        let farInk = CGColor(gray: dark ? 0.60 : 0.46, alpha: 1)
        let equipment = CGColor(gray: 0.53, alpha: 1)
        let accent = CGColor(red: 0.0, green: dark ? 0.84 : 0.49, blue: dark ? 0.82 : 0.51, alpha: 1)
        let load = CGColor(red: 0.80, green: 0.43, blue: 0.15, alpha: 1)
        c.setLineCap(.round)
        c.setLineJoin(.round)

        func line(_ pts: [CGPoint], _ width: CGFloat, _ color: CGColor) {
            guard pts.count >= 2 else { return }
            c.beginPath()
            c.addLines(between: pts)
            c.setLineWidth(width)
            c.setStrokeColor(color)
            c.strokePath()
        }
        func dot(_ p: CGPoint, _ radius: CGFloat, _ color: CGColor) {
            c.setFillColor(color)
            c.fillEllipse(in: CGRect(x: p.x-radius, y: p.y-radius, width: 2*radius, height: 2*radius))
        }
        func offset(_ p: CGPoint, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: p.x+x, y: p.y+y)
        }
        func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
            offset(a, (b.x-a.x)*t, (b.y-a.y)*t)
        }

        var pose = frames[0]
        for (key, start) in frames[0] {
            guard let end = frames[1][key] else { continue }
            pose[key] = zip(start, end).map { mix($0, $1, phase) }
        }
        // A free arm or leg rotates about its joints instead of shortening halfway through a reach.
        for key in reach ?? [] {
            guard let start = frames[0][key], let end = frames[1][key], let origin = pose[key]?.first else { continue }
            var chain = [origin]
            for i in 1..<start.count {
                let a = CGPoint(x: start[i].x-start[i-1].x, y: start[i].y-start[i-1].y)
                let b = CGPoint(x: end[i].x-end[i-1].x, y: end[i].y-end[i-1].y)
                let turn = atan2(a.x*b.y-a.y*b.x, a.x*b.x+a.y*b.y)
                let angle = atan2(a.y,a.x) + turn*phase
                let length = (1-phase)*hypot(a.x,a.y) + phase*hypot(b.x,b.y)
                chain.append(offset(chain[i-1], length*cos(angle), length*sin(angle)))
            }
            pose[key] = chain
        }
        if walking == true {
            // The swing foot clears the floor as it passes the stance foot.
            let swing = cycle < 0.5 ? "leg" : "farLeg"
            let lift = 8 * abs(sin(cycle * 2 * .pi))
            pose[swing]?[2].y -= lift
            pose[swing]?[3].y -= lift
            pose[swing]?[1].x += lift * 0.6
        }
        if let center = pose["crank"]?.first {
            // Opposed pedals travel around the crank. Solve each bent knee from its hip and ankle.
            for (key, angle) in [("leg", cycle * 2 * .pi), ("farLeg", cycle * 2 * .pi + .pi)] {
                guard let hip = pose[key]?.first else { continue }
                let foot = offset(center, 11*cos(angle), 11*sin(angle))
                let ankle = offset(foot, -6, -2)
                let dx = ankle.x-hip.x, dy = ankle.y-hip.y, d = hypot(dx,dy)
                let bend = sqrt(max(0, 22*22 - d*d/4))
                let knee = offset(mix(hip, ankle, 0.5), bend*dy/d, -bend*dx/d)
                pose[key] = [hip, knee, ankle, foot]
                line([center, foot], 2, equipment)
            }
        }

        func body(_ joints: Pose) {
            for key in ["farLeg", "farArm", "farWeight", "neck", "spine", "head", "leg", "arm", "weight", "goblet", "plate"] {
                guard let pts = joints[key], let p = pts.first else { continue }
                let color = moving.contains(key) ? accent : (key.hasPrefix("far") ? farInk : ink)
                switch key {
                case "head":
                    dot(p, 6.7, ink)
                    dot(offset(p, facing.x*6, facing.y*6), 2, ink)
                case "neck": line(pts, 5, ink)
                case "spine":
                    // Rounded rib cage, tapered waist and pelvis share one shoulder-to-hip axis.
                    let hip = pts[1]
                    let length = hypot(hip.x-p.x, hip.y-p.y)
                    let nx = (p.y-hip.y)/length, ny = (hip.x-p.x)/length
                    let widths = [(0.0, 4.2), (0.18, 7.1), (0.46, 6.1), (0.72, 4.3), (0.91, 5.5), (1.0, 4.4)]
                    func contour(_ side: Double) -> [CGPoint] {
                        widths.map { t, w in offset(mix(p,hip,t), side*w*nx, side*w*ny) }
                    }
                    c.beginPath()
                    c.addLines(between: contour(1) + contour(-1).reversed())
                    c.closePath()
                    c.setFillColor(color)
                    c.fillPath()
                    dot(p, 4.3, color)
                    dot(hip, 4.5, color)
                case "weight", "farWeight":
                    line([offset(p,-7,0),offset(p,7,0)], 2, load)
                    for x in [-6.0,6.0] { line([offset(p,x,-3),offset(p,x,3)], 4, load) }
                case "plate", "goblet":
                    dot(p, key == "plate" ? 7 : 5, load)
                    dot(p, 1.5, ink)
                default:
                    let leg = key.lowercased().contains("leg")
                    line(Array(pts.prefix(2)), leg ? 7 : 5, color)
                    line(Array(pts.dropFirst().prefix(2)), leg ? 5 : 3.8, color)
                    dot(pts[1], leg ? 3.6 : 2.7, color)
                    if leg {
                        line(Array(pts.suffix(2)), 4.8, color)
                    } else { dot(pts[2], 3.1, color) }
                }
            }
        }

        line([CGPoint(x: 10,y: floor), CGPoint(x: 140,y: floor)], 1.2, equipment)
        for key in ["rail","support","base2","frame","base","wheel","crank","bars","bench2","bench","seat","box","pad","sled","cable"] {
            guard let pts = pose[key], let p = pts.first else { continue }
            switch key {
            case "wheel": dot(p, 10, equipment); dot(p, 3, ink)
            case "crank": dot(p, 4, equipment)
            case "cable":
                line(pts, 1.4, equipment)
                if let end = pts.last { line([offset(end,0,-4), offset(end,0,4)], 3, load) }
            case "box":
                c.setFillColor(equipment.copy(alpha: 0.15)!)
                c.addLines(between: pts); c.fillPath()
                line(pts, 2.5, equipment)
            default: line(pts, ["sled","seat","bench","pad"].contains(key) ? 4 : 2.2, equipment)
            }
        }
        if ghost {
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            body(frames[0])
            c.setBlendMode(.destinationIn)
            c.setFillColor(CGColor(gray: 1, alpha: 0.18))
            c.fill(CGRect(x: 0, y: 0, width: 150, height: 100))
            c.endTransparencyLayer()
        }
        body(pose)
        if ghost {
            let a = arrow[0], b = arrow[1], angle = atan2(b.y-a.y,b.x-a.x)
            line([a,b], 2, accent)
            for turn in [-0.62,0.62] {
                line([b,offset(b,-5*cos(angle+turn),-5*sin(angle+turn))],2,accent)
            }
        }
    }
}

struct MovementFigure: View {
    let name: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @ViewState private var staticView = false
    static let poses = BundledJSON.resource("movement-poses", as: [String:MovementDiagram].self) ?? [:]

    var body: some View {
        if let diagram = Self.poses[name] {
            VStack {
                if staticView || reduceMotion {
                    HStack {
                        VStack { frame(diagram, cycle: 0, ghost: false); Text("Start") }
                        VStack { frame(diagram, cycle: 0.5, ghost: true); Text("Finish") }
                    }
                } else {
                    TimelineView(.animation(minimumInterval: 1/30)) { tick in
                        let cycle = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2
                        frame(diagram, cycle: cycle, ghost: true)
                    }
                }
                if !reduceMotion {
                    Button(staticView ? "Show animation" : "Compare start and finish") { staticView.toggle() }
                        .buttonStyle(.borderless)
                }
            }.font(.caption)
        }
    }
    private func frame(_ diagram: MovementDiagram, cycle: Double, ghost: Bool) -> some View {
        Canvas { context, size in
            context.withCGContext {
                diagram.draw(in: $0, size: size, phase: (1-cos(cycle * 2 * .pi))/2,
                             cycle: cycle, ghost: ghost, dark: scheme == .dark)
            }
        }.aspectRatio(1.5, contentMode: .fit)
            .accessibilityLabel(name + (ghost ? " movement" : " starting position"))
    }
}
