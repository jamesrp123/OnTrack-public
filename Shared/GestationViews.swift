import SwiftUI

/// A 40-week bar split into trimesters, filled to today's gestational age.
struct GestationBar: View {
    let status: Gestation
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                Capsule().fill(LinearGradient(colors: [.mint, .teal, .indigo], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, w * status.fraction))
                if let d = status.delivery {
                    // Twins: when they usually arrive, before the 40-week end of the bar.
                    Capsule().fill(Color.orange.opacity(0.9))
                        .frame(width: max(3, w * Double(d.end - d.start) / 280), height: height + 4)
                        .offset(x: w * Double(d.start) / 280)
                }
                ForEach([14.0, 28.0], id: \.self) { week in
                    Rectangle().fill(Color.primary.opacity(0.35))
                        .frame(width: 1.5)
                        .offset(x: w * week / 40)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
