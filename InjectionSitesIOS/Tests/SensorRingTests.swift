import XCTest
import CoreGraphics
@testable import InSofina

final class SensorRingTests: XCTestCase {
    func testEveryStrokeStaysOutsideTheNumberOnDiagramAndList() {
        let markers = (0..<3).map { index in
            (RecordItem(area: .LEFT_ARM, zone: 0, mode: .SENSORE, eventDateTime: Int64(index), id: "sensor-\(index)"), index)
        }
        for numberRadius in [CGFloat(10), CGFloat(16)] {
            let rings = SensorRing.layout(markers: markers, activeID: "sensor-0", numberRadius: numberRadius)
            XCTAssertEqual(rings.count, 3)
            for ring in rings {
                XCTAssertGreaterThan(ring.radius - ring.outlineWidth / 2, numberRadius)
            }
            XCTAssertTrue(rings[0].isCurrent)
            XCTAssertGreaterThan(rings[0].lineWidth, rings[1].lineWidth)
            XCTAssertEqual(rings.map(\.stage), [0, 1, 2])
            if numberRadius == 16 {
                XCTAssertLessThan(rings[2].radius + rings[2].outlineWidth / 2, 31, "Gli anelli devono rientrare nel badge dell’elenco")
            }
        }
    }

    func testRingStagesAndCurrentSensorFollowEventTime() {
        let now: Int64 = 2_000_000_000_000
        let newer = RecordItem(area: .ABDOMEN, zone: 2, mode: .SENSORE, eventDateTime: now - 86_400_000, createdAt: 1, id: "new")
        let older = RecordItem(area: .ABDOMEN, zone: 2, mode: .SENSORE, eventDateTime: now - 20 * 86_400_000, createdAt: 999, id: "old")
        let hidden = RecordItem(area: .ABDOMEN, zone: 2, mode: .SENSORE, eventDateTime: now - 40 * 86_400_000, id: "hidden")
        let state = AppState(records: [older, hidden, newer])
        let rings = SensorRing.layout(markers: Visuals.markers(state: state, area: .ABDOMEN, zone: 2, now: now),
                                      activeID: activeSensor(state.records)?.id, numberRadius: 10)
        XCTAssertEqual(rings.map(\.stage), [0, 2])
        XCTAssertEqual(rings.map(\.isCurrent), [true, false])
        XCTAssertTrue(SensorRing.layout(markers: [], activeID: nil, numberRadius: 10).isEmpty)
    }
}
