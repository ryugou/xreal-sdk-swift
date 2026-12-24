import CoreGraphics
import Foundation
import simd
import Testing
@testable import XrealEye

/// 見つける画像の登録と、登録できない理由を確かめます。
struct ReferenceImageTests {
    @Test func 縦横の比から高さを求める() throws {
        let image = try ReferenceImage(name: "表紙", image: Poster(seed: 1, height: 1.4).image(width: 500), width: 0.2)
        #expect(image.name == "表紙")
        #expect(image.width == 0.2)
        #expect(abs(image.height - 0.28) < 1e-6)
    }

    @Test(arguments: UnusableValues.lengths) func 幅が正しくなければ断る(width: Float) throws {
        let picture = try Poster(seed: 1).image(width: 400)
        expectError(ReferenceImageError.invalidWidth(width)) { try ReferenceImage(name: "", image: picture, width: width) }
    }

    /// 映像の中で見分けられない画像です。
    enum Unclear: CaseIterable {
        case blank, arrow, small, checkers, dots, stripes, tiled, star, turned, strip, tiny

        func image() throws -> CGImage {
            switch self {
            case .strip: return try Poster(seed: 1, height: 0.08).image(width: 1200)
            case .tiny: return try Poster(seed: 1).image(width: 1)
            default: break
            }
            let part = try Poster(seed: 1, height: self == .turned ? 0.5 : self == .tiled ? 3 : 1).image(width: 800)
            return try Poster.image(width: 800, height: 1) { context in
                context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
                context.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1))
                draw(in: context, part: part)
            }
        }

        /// - Parameter part: 並べたり、小さく描いたりする模様です。
        private func draw(in context: CGContext, part: CGImage) {
            let cells = (0..<100).map { CGRect(x: Double($0 % 10) / 10, y: Double($0 / 10) / 10, width: 0.1, height: 0.1) }
            switch self {
            case .arrow:
                context.fill(CGRect(x: 0.1, y: 0.4, width: 0.45, height: 0.2))
                context.addLines(between: [CGPoint(x: 0.55, y: 0.2), CGPoint(x: 0.55, y: 0.8), CGPoint(x: 0.9, y: 0.5)])
                context.fillPath()
            case .small: context.draw(part, in: CGRect(x: 0.375, y: 0.375, width: 0.25, height: 0.25))
            case .checkers: context.fill(cells.enumerated().filter { ($0.offset + $0.offset / 10) % 2 == 0 }.map(\.element))
            case .dots: cells.forEach { context.fillEllipse(in: $0.insetBy(dx: 0.02, dy: 0.02)) }
            case .stripes: context.fill((0..<10).map { CGRect(x: 0, y: Double($0) / 10, width: 1, height: 0.05) })
            case .tiled: (0..<3).forEach { context.draw(part, in: CGRect(x: Double($0) / 3, y: 0, width: 1.0 / 3, height: 1)) }
            case .star:
                // 72度回すと、同じ形になります。
                context.addLines(between: (0..<10).map { index in
                    let (angle, radius) = (Double(index) * .pi / 5, index % 2 == 0 ? 0.45 : 0.18)
                    return CGPoint(x: 0.5 + radius * sin(angle), y: 0.5 + radius * cos(angle))
                })
                context.fillPath()
            case .turned:
                // 180度回すと、同じ模様になります。
                for _ in 0..<2 {
                    context.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 0.5))
                    context.translateBy(x: 1, y: 1)
                    context.rotate(by: .pi)
                }
            case .blank, .strip, .tiny: break
            }
        }
    }

    @Test(arguments: Unclear.allCases) func 映像の中で見分けられない画像は断る(kind: Unclear) throws {
        let picture = try kind.image()
        #expect(throws: ReferenceImageError.notDistinctive) { try ReferenceImage(name: "", image: picture, width: 0.2) }
    }

    /// 縮めると、縦か横が1画素になる画像です。
    @Test(arguments: [(640, 2), (1000, 3), (1000, 4), (2000, 5), (2000, 1), (4, 1000), (5, 2000), (1, 2000)])
    func 極端に細長い画像も断る(width: Int, height: Int) throws {
        let picture = try Poster(seed: 1, height: Double(height) / Double(width)).image(width: width)
        #expect((picture.width, picture.height) == (width, height))
        #expect(throws: ReferenceImageError.notDistinctive) { try ReferenceImage(name: "", image: picture, width: 0.2) }
    }

    @Test func 長さが幅の3倍の画像も登録できる() throws {
        let picture = try Poster(seed: 6, height: 1.0 / 3).image(width: 800)
        #expect(throws: Never.self) { try ReferenceImage(name: "", image: picture, width: 0.3) }
    }

    @Test func 透明なところは白い紙とみなす() async throws {
        let poster = Poster(seed: 1)
        let image = try ReferenceImage(name: "カード", image: poster.image(width: 800, isClear: true), width: 0.3)
        let sheet = PosterCamera.Sheet(poster: poster, position: [0, 0, -0.5])
        let frame = try await PosterCamera.small.frame([sheet])
        var finder = ImageFinder(images: [image], camera: PosterCamera.small.viewpoint)
        let found = finder.find(in: try GrayImage(frame), for: .front, at: 0)
        #expect(simd_distance(try #require(found).position, sheet.position) < 0.002)
    }
}
