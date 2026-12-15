import SwiftUI

struct SensorRing {
    let stage: Int
    let isCurrent: Bool
    let radius: CGFloat
    var lineWidth: CGFloat { isCurrent ? 3 : 2 }
    var outlineWidth: CGFloat { lineWidth + 2 }

    static func layout(markers: [(RecordItem, Int)], activeID: String?, numberRadius: CGFloat) -> [SensorRing] {
        markers.prefix(3).enumerated().map { index, marker in
            SensorRing(stage: marker.1, isCurrent: marker.0.id == activeID,
                       radius: numberRadius + 3 + CGFloat(index) * 4)
        }
    }

    static func draw(_ rings: [SensorRing], center: CGPoint, context: inout GraphicsContext) {
        for ring in rings {
            let path = Path(ellipseIn: CGRect(x: center.x - ring.radius, y: center.y - ring.radius,
                                              width: ring.radius * 2, height: ring.radius * 2))
            // Strokes only: even the widest outline stays outside the number badge.
            // The dark edge keeps the oldest, pale stage visible on light artwork.
            context.stroke(path, with: .color(.black.opacity(0.45)), lineWidth: ring.outlineWidth)
            context.stroke(path, with: .color(Visuals.sensorColors[ring.stage]), lineWidth: ring.lineWidth)
        }
    }
}

struct ZoneNumberBadge: View {
    let number: Int
    let color: Color
    let markers: [(RecordItem, Int)]
    let activeID: String?
    var body: some View {
        ZStack {
            Canvas { context, size in
                SensorRing.draw(SensorRing.layout(markers: markers, activeID: activeID, numberRadius: 16),
                                center: CGPoint(x: size.width / 2, y: size.height / 2), context: &context)
            }
            Text("\(number)").bold().foregroundStyle(.white)
                .frame(width: 32, height: 32).background(color, in: Circle())
        }
        .frame(width: 62, height: 62)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Posizione \(number)" + (markers.isEmpty ? "" : ", sensore presente"))
    }
}
