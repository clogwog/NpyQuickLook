import ImageIO
import XCTest
@testable import NpyCore

final class NpyCoreTests: XCTestCase {
    func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func npy(_ name: String) throws -> NpyArray { try NpyParser.parse(fixture(name)) }

    // MARK: - .npy header + values

    func testFloat32Matrix() throws {
        let a = try npy("f32_2d.npy")
        XCTAssertEqual(a.header.shape, [3, 4])
        XCTAssertEqual(a.header.descr, "<f4")
        XCTAssertFalse(a.header.fortranOrder)
        XCTAssertEqual(a.count, 12)
        XCTAssertEqual(a.double(at: 0), 0)
        XCTAssertEqual(a.double(at: 11), 11)
        XCTAssertEqual(a.format(at: 5), "5")
    }

    func testInt64() throws {
        let a = try npy("i64_1d.npy")
        XCTAssertEqual(a.dtype, .int(bytes: 8, signed: true))
        XCTAssertEqual((0..<4).map { a.format(at: $0) }, ["-3", "0", "7", "1099511627776"])
    }

    func testUInt8Image() throws {
        let a = try npy("u8_img.npy")
        XCTAssertEqual(a.header.shape, [16, 24, 3])
        XCTAssertEqual(a.double(at: 300), Double(300 % 256))
    }

    func testBool() throws {
        let a = try npy("bool.npy")
        XCTAssertEqual((0..<3).map { a.format(at: $0) }, ["True", "False", "True"])
    }

    func testFloat16() throws {
        let a = try npy("f16.npy")
        XCTAssertEqual((0..<3).map { a.double(at: $0) }, [1.5, -2.0, 0.25])
    }

    func testComplex64() throws {
        let a = try npy("c64.npy")
        XCTAssertEqual(a.format(at: 0), "1+2j")
        XCTAssertEqual(a.format(at: 1), "-0-3.5j") // numpy stores -3.5j with real part -0.0
    }

    func testFortranOrderIsReadInLogicalCOrder() throws {
        let a = try npy("fortran.npy")
        XCTAssertTrue(a.header.fortranOrder)
        XCTAssertEqual((0..<6).map { a.double(at: $0) }, [0, 1, 2, 3, 4, 5])
    }

    func testBigEndian() throws {
        let a = try npy("be_f8.npy")
        XCTAssertEqual(a.double(at: 0), 1.25)
        XCTAssertEqual(a.double(at: 1), -7.5)
    }

    func testUnicodeAndBytes() throws {
        let u = try npy("unicode.npy")
        XCTAssertEqual(u.format(at: 0), "'ab'")
        XCTAssertEqual(u.format(at: 1), "'héllo'")
        let b = try npy("bytes.npy")
        XCTAssertEqual(b.format(at: 0), "b'xy'")
        XCTAssertEqual(b.format(at: 1), "b'abc'")
    }

    func testScalarAndEmpty() throws {
        let s = try npy("scalar.npy")
        XCTAssertEqual(s.header.shape, [])
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s.double(at: 0), 3.5)
        let e = try npy("empty.npy")
        XCTAssertEqual(e.header.shape, [0])
        XCTAssertEqual(e.count, 0)
    }

    func testVersion2Header() throws {
        let a = try npy("v2.npy")
        XCTAssertEqual(a.header.version, 2)
        XCTAssertEqual((0..<3).map { a.double(at: $0) }, [1, 2, 3])
    }

    func testStructuredAndObjectAreReportedNotCrashing() throws {
        let s = try npy("structured.npy")
        guard case .unsupported = s.dtype else { return XCTFail("structured should be unsupported") }
        XCTAssertEqual(s.header.shape, [1])
        let o = try npy("object.npy")
        guard case .unsupported = o.dtype else { return XCTFail("object should be unsupported") }
    }

    func testGarbageThrows() {
        XCTAssertThrowsError(try NpyParser.parse(Data("hello".utf8)))
    }

    func testStats() throws {
        let st = try XCTUnwrap(try npy("f32_2d.npy").stats())
        XCTAssertEqual(st.min, 0)
        XCTAssertEqual(st.max, 11)
        XCTAssertEqual(st.mean, 5.5, accuracy: 1e-9)
    }

    // MARK: - .npz

    func testStoredNpz() throws {
        let entries = try NpzReader.entries(fixture("stored.npz"))
        XCTAssertEqual(entries.map(\.name), ["a.npy", "b.npy"])
        let a = try NpyParser.parse(entries[0].data())
        XCTAssertEqual(a.header.shape, [5])
        XCTAssertEqual(a.double(at: 4), 4)
        let b = try NpyParser.parse(entries[1].data())
        XCTAssertEqual((0..<4).map { b.double(at: $0) }, [1, 0, 0, 1])
    }

    func testCompressedNpz() throws {
        let entries = try NpzReader.entries(fixture("compressed.npz"))
        XCTAssertEqual(entries.map(\.name), ["x.npy", "y.npy"])
        let x = try NpyParser.parse(entries[0].data())
        XCTAssertEqual(x.count, 1000)
        XCTAssertEqual(x.double(at: 999), 1.0)
        let y = try NpyParser.parse(entries[1].data())
        XCTAssertEqual(y.dtype, .int(bytes: 2, signed: false))
        XCTAssertEqual(y.double(at: 3), 4)
    }

    func testZip64Npz() throws {
        let entries = try NpzReader.entries(fixture("zip64.npz"))
        XCTAssertEqual(entries.map(\.name), ["big.npy"])
        let a = try NpyParser.parse(entries[0].data())
        XCTAssertEqual(a.double(at: 9), 9)
    }

    func testPartialInflateGivesTruncatedArray() throws {
        let x = try NpzReader.entries(fixture("compressed.npz"))[0]
        let a = try NpyParser.parse(x.data(maxBytes: 1024))
        XCTAssertEqual(a.count, 1000)
        XCTAssertLessThan(a.available, 1000)
        XCTAssertGreaterThan(a.available, 0)
        XCTAssertEqual(a.double(at: 0), 0)
    }

    // MARK: - rendering

    func testHTMLRendersNpz() throws {
        let doc = NpyDocument.load(data: try fixture("compressed.npz"), fileName: "compressed.npz")
        let page = HTMLRenderer.render(doc)
        XCTAssertTrue(page.html.contains("x"))
        XCTAssertTrue(page.html.contains("float64"))
        XCTAssertTrue(page.html.contains("(1000,)"))
        XCTAssertTrue(page.html.contains("uint16"))
    }

    func testHTMLEscapesAndShowsImageForUInt8() throws {
        let doc = NpyDocument.load(data: try fixture("u8_img.npy"), fileName: "<u8>.npy")
        let page = HTMLRenderer.render(doc)
        XCTAssertTrue(page.html.contains("&lt;u8&gt;.npy"))
        XCTAssertEqual(page.images.count, 1)
        let png = try XCTUnwrap(page.images.values.first)
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    // MARK: - image stacks

    func page(_ name: String) throws -> RenderedPage {
        HTMLRenderer.render(NpyDocument.load(data: try fixture(name), fileName: name))
    }

    /// Gray value of pixel (0, 0) of a PNG.
    func firstPixel(_ png: Data) throws -> UInt8 {
        let src = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let img = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        var px: UInt8 = 0
        let ctx = try XCTUnwrap(CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        ctx.draw(img, in: CGRect(x: 0, y: 1 - img.height, width: img.width, height: img.height))
        return px
    }

    func testGrayStackShowsOneImagePerFrame() throws {
        let p = try page("stack_gray.npy")   // (8, 64, 192)
        XCTAssertEqual(p.images.count, 8)
        XCTAssertTrue(p.html.contains(">[0]<"))
        XCTAssertTrue(p.html.contains(">[7]<"))
    }

    func testRGBStackShowsOneImagePerFrame() throws {
        XCTAssertEqual(try page("stack_rgb.npy").images.count, 5)   // (5, 32, 32, 3)
    }

    func testLongStackIsCappedAt16Frames() throws {
        let p = try page("stack_many.npy")   // (20, 16, 16)
        XCTAssertEqual(p.images.count, 16)
        XCTAssertTrue(p.html.contains("4 more frames"))
    }

    func testStackUsesOneRangeForAllFrames() throws {
        let p = try page("stack_float.npy")  // frame 0 all 0.0, frame 1 all 4.0
        XCTAssertEqual(p.images.count, 2)
        let names = p.images.keys.sorted()
        XCTAssertEqual(try firstPixel(p.images[names[0]]!), 0)
        XCTAssertEqual(try firstPixel(p.images[names[1]]!), 255)
    }

    func testSingleImagesStillWork() throws {
        XCTAssertEqual(try page("u8_img.npy").images.count, 1)     // (16, 24, 3) is one RGB image, not 16 frames
        XCTAssertEqual(try page("f32_2d.npy").images.count, 0)     // (3, 4) too small
    }

    func testHTMLReportsUnsupported() throws {
        let page = HTMLRenderer.render(NpyDocument.load(data: try fixture("object.npy"), fileName: "object.npy"))
        XCTAssertTrue(page.html.contains("not supported"))
    }
}
