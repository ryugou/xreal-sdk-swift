import Foundation
import simd

/// 数が並んだ、記録の欄です。ありえない値だったときに、どの欄かを知らせます。
private struct Measurements: Decodable {
    let field: String
    let values: [Double]

    init(from decoder: any Decoder) throws {
        field = decoder.codingPath.field
        values = try [Double](from: decoder)
    }

    init(_ values: [Double], in field: String) {
        self.field = field
        self.values = values
    }

    /// ありえない値だったときに投げます。
    var unreadable: GlassesControlError { .calibrationUnreadable(field: field) }

    func values(count: Int) throws(GlassesControlError) -> [Double] {
        guard values.count == count else { throw unreadable }
        return values
    }
}

private extension [any CodingKey] {
    /// 記録の始めからたどった、欄の名前です。
    var field: String { filter { $0.intValue == nil }.map(\.stringValue).joined(separator: ".") }
}

/// メガネに入っている、工場で測った値の記録（JSON）です。使う欄だけを読みます。記録にある個体番号は読みません。
private struct FactoryRecord: Decodable {
    struct Cameras<Values: Decodable>: Decodable {
        /// カメラがなければ `nil` です。
        let first: Values?

        private enum CodingKeys: String, CodingKey {
            case first = "device_1"
        }
    }

    struct Lens: Decodable {
        /// ゆがみの決まりです。ほかの決まりの係数は読みません。
        enum Model: String, Decodable {
            case radial
        }

        let model: Model
        let focalLength: Measurements
        let center: Measurements
        let distortion: Measurements
        let resolution: Measurements

        private enum CodingKeys: String, CodingKey {
            case model = "camera_model", focalLength = "fc", center = "cc", distortion = "kc", resolution
        }
    }

    struct Mount: Decodable {
        let position: Measurements
        let rotation: Measurements

        private enum CodingKeys: String, CodingKey {
            case position = "imu_p_cam", rotation = "imu_q_cam"
        }
    }

    struct Displays: Decodable {
        /// 位置と向きの基準です。ほかの基準で測った値は読みません。
        enum Base: String, Decodable {
            case sensor = "IMU"
        }

        let base: Base
        let resolution: Measurements
        let leftMatrix: Measurements
        let leftPosition: Measurements
        let leftRotation: Measurements
        let rightMatrix: Measurements
        let rightPosition: Measurements
        let rightRotation: Measurements

        private enum CodingKeys: String, CodingKey {
            case base = "target_type", resolution
            case leftMatrix = "k_left_display", leftPosition = "target_p_left_display", leftRotation = "target_q_left_display"
            case rightMatrix = "k_right_display", rightPosition = "target_p_right_display", rightRotation = "target_q_right_display"
        }
    }

    let displays: Displays
    /// カメラの視野です。
    let colorCamera: Cameras<Lens>?
    /// 同じカメラの位置と向きです。こちらの欄にだけ入っています。
    let trackingCamera: Cameras<Mount>?

    private enum CodingKeys: String, CodingKey {
        case displays = "display", colorCamera = "RGB_camera", trackingCamera = "SLAM_camera"
    }

    init(_ text: String) throws(GlassesControlError) {
        do {
            self = try JSONDecoder().decode(Self.self, from: Data(text.utf8))
        } catch DecodingError.keyNotFound(let key, let context) {
            throw .calibrationUnreadable(field: (context.codingPath + [key]).field)
        } catch DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context),
                DecodingError.dataCorrupted(let context) {
            throw .calibrationUnreadable(field: context.codingPath.field)
        } catch {
            throw .calibrationUnreadable(field: "")
        }
    }
}

extension GlassesCalibration {
    /// 工場で測った値の記録を読みます。足りない欄か、ありえない値があれば、その欄の名前を付けて投げます。
    init(factoryRecord text: String) throws(GlassesControlError) {
        let record = try FactoryRecord(text)
        let displays = record.displays
        let left = try Placement(position: displays.leftPosition, rotation: displays.leftRotation)
        let right = try Placement(position: displays.rightPosition, rotation: displays.rightRotation)
        let origin = (left.position + right.position) / 2
        var camera: GlassesViewpoint?
        if let values = record.colorCamera?.first {
            guard let mount = record.trackingCamera?.first else { throw .calibrationUnreadable(field: "SLAM_camera.device_1") }
            camera = GlassesViewpoint(
                try Placement(position: mount.position, inverseRotation: mount.rotation), origin: origin,
                lens: try LensModel(
                    focalLength: values.focalLength, center: values.center, resolution: values.resolution, distortion: values.distortion))
        }
        self.init(
            leftEye: GlassesViewpoint(
                left, origin: origin, lens: try LensModel(matrix: displays.leftMatrix, resolution: displays.resolution)),
            rightEye: GlassesViewpoint(
                right, origin: origin, lens: try LensModel(matrix: displays.rightMatrix, resolution: displays.resolution)),
            camera: camera)
    }
}

private extension GlassesViewpoint {
    init(_ placement: Placement, origin: SIMD3<Double>, lens: LensModel) {
        self.init(
            position: SIMD3<Float>(placement.position - origin), orientation: simd_quatf(placement.orientation), lens: lens)
    }
}

/// センサーの座標（右がX、下がY、前がZ）で測った位置と向きを、上がY、手前がZの座標に直したものです。
private struct Placement {
    /// メガネの幅より大きい値は、壊れているとみなします。単位はmです。
    private static let farthest = 0.2
    /// 向きの四元数の長さが1とみなせる、差の上限です。
    private static let lengthTolerance = 0.01

    let position: SIMD3<Double>
    let orientation: simd_quatd

    /// - Parameter rotation: 部品の座標からセンサーの座標への回転です。x、y、z、wの順に並びます。
    init(position: Measurements, rotation: Measurements) throws(GlassesControlError) {
        let place = try position.values(count: 3)
        self.position = [place[0], -place[1], -place[2]]
        guard simd_length(self.position) < Self.farthest else { throw position.unreadable }
        let turn = try rotation.values(count: 4)
        let quaternion = simd_quatd(ix: turn[0], iy: -turn[1], iz: -turn[2], r: turn[3])
        guard abs(quaternion.length - 1) < Self.lengthTolerance else { throw rotation.unreadable }
        orientation = quaternion.normalized
    }

    /// - Parameter inverseRotation: 逆向きの回転です。カメラの向きは、画面とは逆の決まり（JPL）で記録されています。
    init(position: Measurements, inverseRotation: Measurements) throws(GlassesControlError) {
        let values = inverseRotation.values
        try self.init(
            position: position, rotation: Measurements(values.prefix(3).map { -$0 } + values.dropFirst(3), in: inverseRotation.field))
    }
}

private extension LensModel {
    /// これより短い焦点距離は、壊れているとみなします。画像の幅と高さを1としたもので、約157度の視野にあたります。
    static let shortestFocalLength = 0.1

    /// 画素で測った値を、画像の幅いっぱいで上下中央の、16:9の範囲を1とする値に直します。受け取る映像と、メガネに出す画面が写る範囲です。
    init(
        focalLength: Measurements, center: Measurements, resolution: Measurements, distortion: Measurements
    ) throws(GlassesControlError) {
        let (focal, middle) = (try focalLength.values(count: 2), try center.values(count: 2))
        let (pixels, bend) = (try resolution.values(count: 2), try distortion.values(count: 5))
        let size = SIMD2(pixels[0], pixels[0] * 9 / 16)
        let top = (pixels[1] - size.y) / 2
        guard size.x > 0, top >= 0 else { throw resolution.unreadable }
        self.init(
            focalLength: SIMD2(focal[0], focal[1]) / size, center: SIMD2(middle[0], middle[1] - top) / size,
            radial: [bend[0], bend[1], bend[4]], tangential: [bend[2], bend[3]])
        guard self.focalLength.min() > Self.shortestFocalLength else { throw focalLength.unreadable }
        guard self.center.min() > 0, self.center.max() < 1 else { throw center.unreadable }
        guard isReversible else { throw distortion.unreadable }
    }

    /// 画面の値です。3行3列の行列で、ゆがみはありません。
    init(matrix: Measurements, resolution: Measurements) throws(GlassesControlError) {
        let values = try matrix.values(count: 9)
        try self.init(
            focalLength: Measurements([values[0], values[4]], in: matrix.field),
            center: Measurements([values[2], values[5]], in: matrix.field), resolution: resolution,
            distortion: Measurements([0, 0, 0, 0, 0], in: matrix.field))
    }
}
