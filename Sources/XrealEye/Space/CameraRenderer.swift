import CoreVideo
import Metal

/// メガネに出しているものを、カメラの映像と同じ範囲に描きます。
final class CameraRenderer {
    /// 3Dの物体を描く画像の、範囲と大きさです。
    let layout: SpaceLayout

    private let camera: GlassesViewpoint
    private let width: Int
    private let height: Int
    private let compositor: SpaceCompositor
    /// レンズに合わせて曲げる前の画像です。
    private let flat: any MTLTexture
    /// ``CameraScreen/places`` です。
    private let places: any MTLBuffer
    private let buffers = PictureBuffers()

    /// - Parameters:
    ///   - width: 映像の幅（画素）です。
    ///   - height: 映像の高さ（画素）です。
    init(camera: GlassesViewpoint, width: Int, height: Int, compositor: SpaceCompositor) throws {
        let screen = CameraScreen(camera: camera, width: width, height: height)
        flat = try compositor.device.makeTexture(
            SpaceCompositor.screenFormat, width: Int(screen.size.x), height: Int(screen.size.y),
            usage: [.renderTarget, .shaderRead])
        places = try compositor.device.makeBuffer(of: screen.places)
        layout = SpaceLayout(screens: [screen.viewpoint], size: screen.size)
        self.camera = camera
        self.width = width
        self.height = height
        self.compositor = compositor
    }

    func fits(_ camera: GlassesViewpoint, width: Int, height: Int) -> Bool {
        self.camera == camera && self.width == width && self.height == height
    }

    /// GPUが描き終わるまで待ちます。
    ///
    /// - Parameters:
    ///   - objects: カメラの視点で描いた3Dの物体です。描いたときから頭が動いた分だけ、ずらします。
    ///   - panels: 奥から順に重ねる板です。
    ///   - pose: 映像を撮影したときの、頭の姿勢です。
    /// - Returns: 何も重ねないところが透明な画像です。色は画面に出す値で、アルファを掛けてあります。
    func render(_ objects: SpacePicture?, _ panels: [PanelPicture], for pose: HeadPose) throws -> CVPixelBuffer {
        let picture = try buffers.buffer(width: width, height: height)
        let target = try compositor.device.makeTexture(sharing: picture, format: SpaceCompositor.screenFormat, usage: .renderTarget)
        let commands = try compositor.compose(objects, panels, on: layout.screens, for: pose, onto: flat, isOpaque: false)
        try compositor.bend(flat, places, onto: target, with: commands)
        try commands.finish()
        return picture
    }
}
