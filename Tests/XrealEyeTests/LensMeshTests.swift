import simd
import Testing
@testable import XrealEye

struct LensMeshTests {
    @Test(arguments: [(GlassesCalibration.typicalCamera, 0.2), (GlassesCalibration.uneven.camera!, 0.5)])
    func 升目の中でもレンズのゆがみとのずれは1画素の半分より小さい(camera: GlassesViewpoint, limit: Double) {
        let (columns, rows) = (LensMesh.columns, LensMesh.rows)
        let directions = LensMesh.directions(through: camera.lens)
        #expect(directions.count == (columns + 1) * (rows + 1))
        var largest = 0.0
        for row in 0..<rows {
            for column in 0..<columns {
                // 1つの升目は、右上と左下を結ぶ線で2つの三角形に分けます。ずれは、線の真ん中で大きくなります。
                let corner = row * (columns + 1) + column
                let middle = (directions[corner + 1] + directions[corner + columns + 1]) / 2
                let place = SIMD2(Double(column) + 0.5, Double(row) + 0.5) / SIMD2(Double(columns), Double(rows))
                largest = max(largest, simd_length((camera.lens.projected(middle) - place) * [1280, 720]))
            }
        }
        #expect(largest < limit, "ずれは\(largest)画素")
    }
}
