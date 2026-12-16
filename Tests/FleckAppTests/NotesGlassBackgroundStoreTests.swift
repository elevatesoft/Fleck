import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import FleckApp

struct NotesGlassBackgroundStoreTests {
  @Test func StoredImageRoundTripsAsSinglePNGFile() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    let source = try fixture.makeImageFile("photo.png", width: 640, height: 400)

    let imported = try await fixture.store.replace(with: source)
    #expect(imported.width == 640)
    #expect(imported.height == 400)
    #expect(try fixture.storedFileNames() == [NotesGlassBackgroundStore.fileName])
    #expect(try fixture.storedImageType() == .png)

    let reloaded = await fixture.reloadedStore().load()
    let loaded = try #require(reloaded)
    #expect(loaded.width == 640)
    #expect(loaded.height == 400)
  }

  @Test func ReplacementOverwritesPreviousImage() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    let first = try fixture.makeImageFile("first.png", width: 640, height: 400)
    let second = try fixture.makeImageFile("second.png", width: 320, height: 800)

    _ = try await fixture.store.replace(with: first)
    let replacement = try await fixture.store.replace(with: second)
    #expect(replacement.width == 320)
    #expect(replacement.height == 800)
    #expect(try fixture.storedFileNames() == [NotesGlassBackgroundStore.fileName])

    let reloaded = await fixture.reloadedStore().load()
    let loaded = try #require(reloaded)
    #expect(loaded.width == 320)
    #expect(loaded.height == 800)
  }

  @Test func MissingStoredImageLoadsNil() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }

    let loaded = await fixture.store.load()
    #expect(loaded == nil)
    #expect(try fixture.storedFileNames().isEmpty)
  }

  @Test func CorruptStoredImageLoadsNil() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    try FileManager.default.createDirectory(at: fixture.rootURL, withIntermediateDirectories: true)
    try Data("not an image".utf8).write(to: fixture.storedImageURL, options: .atomic)

    let loaded = await fixture.store.load()
    #expect(loaded == nil)
  }

  @Test func StoredImageOutsidePersistedContractLoadsNil() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    try FileManager.default.createDirectory(at: fixture.rootURL, withIntermediateDirectories: true)

    let oversized = try fixture.makeImageFile("oversized.png", width: 2_100, height: 16)
    try FileManager.default.copyItem(at: oversized, to: fixture.storedImageURL)
    let oversizedImage = await fixture.store.load()
    #expect(oversizedImage == nil)

    let wrongFormat = try fixture.makeImageFile("photo.jpg", width: 64, height: 48, type: .jpeg)
    try FileManager.default.removeItem(at: fixture.storedImageURL)
    try FileManager.default.copyItem(at: wrongFormat, to: fixture.storedImageURL)
    let formattedImage = await fixture.store.load()
    #expect(formattedImage == nil)
  }

  @Test func InvalidSourcePreservesPreviousImage() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    let valid = try fixture.makeImageFile("valid.png", width: 320, height: 200)
    _ = try await fixture.store.replace(with: valid)
    let previousBytes = try Data(contentsOf: fixture.storedImageURL)

    let invalid = try fixture.makeTextFile("broken.png", contents: "not an image")
    await #expect(throws: NotesGlassBackgroundStoreError.unsupportedImage) {
      _ = try await fixture.store.replace(with: invalid)
    }

    #expect(try Data(contentsOf: fixture.storedImageURL) == previousBytes)
    let reloaded = await fixture.store.load()
    let loaded = try #require(reloaded)
    #expect(loaded.width == 320)
    #expect(loaded.height == 200)
  }

  @Test func OversizedSourceIsRejected() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    let oversized = try fixture.makeSparseFile(
      "oversized.png",
      byteCount: NotesGlassBackgroundStore.maximumSourceBytes + 1
    )

    await #expect(throws: NotesGlassBackgroundStoreError.imageTooLarge) {
      _ = try await fixture.store.replace(with: oversized)
    }
    #expect(try fixture.storedFileNames().isEmpty)
  }

  @Test func NonLocalSourceIsRejected() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    let remote = try #require(URL(string: "https://example.com/background.png"))
    let missing = fixture.sourceRoot.appendingPathComponent("absent.png", isDirectory: false)

    await #expect(throws: NotesGlassBackgroundStoreError.nonLocalSource) {
      _ = try await fixture.store.replace(with: remote)
    }
    await #expect(throws: NotesGlassBackgroundStoreError.unsupportedImage) {
      _ = try await fixture.store.replace(with: missing)
    }
    #expect(try fixture.storedFileNames().isEmpty)
  }

  @Test(arguments: [
    (width: 4_096, height: 1_024, expectedWidth: 2_048, expectedHeight: 512),
    (width: 1_024, height: 4_096, expectedWidth: 512, expectedHeight: 2_048),
    (width: 3_000, height: 3_000, expectedWidth: 2_048, expectedHeight: 2_048),
  ])
  func DownscalesLargeImageToMaximumEdge(
    width: Int,
    height: Int,
    expectedWidth: Int,
    expectedHeight: Int
  ) async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    let source = try fixture.makeImageFile("large.png", width: width, height: height)

    let imported = try await fixture.store.replace(with: source)
    #expect(imported.width == expectedWidth)
    #expect(imported.height == expectedHeight)

    let reloaded = await fixture.store.load()
    let loaded = try #require(reloaded)
    #expect(loaded.width == expectedWidth)
    #expect(loaded.height == expectedHeight)
  }

  @Test func AppliesOrientationAndStripsSourceMetadata() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    let source = try fixture.makeImageFile(
      "rotated.jpg",
      width: 640,
      height: 320,
      type: .jpeg,
      properties: [
        kCGImagePropertyOrientation: 6,
        kCGImagePropertyExifDictionary: [
          kCGImagePropertyExifUserComment: "private annotation"
        ],
        kCGImagePropertyGPSDictionary: [
          kCGImagePropertyGPSLatitude: 1.3521,
          kCGImagePropertyGPSLatitudeRef: "N",
          kCGImagePropertyGPSLongitude: 103.8198,
          kCGImagePropertyGPSLongitudeRef: "E",
        ],
        kCGImagePropertyTIFFDictionary: [
          kCGImagePropertyTIFFArtist: "Someone"
        ],
      ]
    )

    let imported = try await fixture.store.replace(with: source)
    #expect(imported.width == 320)
    #expect(imported.height == 640)

    let reloaded = await fixture.store.load()
    let loaded = try #require(reloaded)
    #expect(loaded.width == 320)
    #expect(loaded.height == 640)

    let properties = try fixture.storedProperties()
    #expect(properties[kCGImagePropertyGPSDictionary] == nil)
    #expect(properties[kCGImagePropertyTIFFDictionary] == nil)
    let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
    #expect(exif?[kCGImagePropertyExifUserComment] == nil)
    let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    #expect(orientation == 1)
  }

  @Test func VectorSourceIsRejected() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    let svg = try fixture.makeTextFile(
      "mark.svg",
      contents: """
        <svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">\
        <rect width="10" height="10"/></svg>
        """
    )

    await #expect(throws: NotesGlassBackgroundStoreError.unsupportedImage) {
      _ = try await fixture.store.replace(with: svg)
    }
    #expect(try fixture.storedFileNames().isEmpty)
  }

  @Test func CropKeepsOriginalForRecropping() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    let source = try fixture.makeImageFile("photo.png", width: 640, height: 400)
    _ = try await fixture.store.replace(with: source)

    let cropped = try await fixture.store.crop(to: CGRect(x: 40, y: 20, width: 320, height: 180))
    #expect(cropped.width == 320)
    #expect(cropped.height == 180)

    let reloaded = fixture.reloadedStore()
    let loadedImage = await reloaded.load()
    #expect(loadedImage?.width == 320)
    let loadedSource = await reloaded.loadCropSource()
    let cropSource = try #require(loadedSource)
    #expect(cropSource.image.width == 640)
    #expect(cropSource.image.height == 400)
    #expect(cropSource.crop == CGRect(x: 40, y: 20, width: 320, height: 180))

    let recropped = try await reloaded.crop(to: CGRect(x: 0, y: 0, width: 640, height: 400))
    #expect(recropped.width == 640)
    let fullSource = await reloaded.loadCropSource()
    #expect(fullSource?.crop == nil)
  }

  @Test func ReplacementAndRemovalDiscardCropOriginal() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }
    let first = try fixture.makeImageFile("first.png", width: 640, height: 400)
    let second = try fixture.makeImageFile("second.png", width: 300, height: 200)
    _ = try await fixture.store.replace(with: first)
    _ = try await fixture.store.crop(to: CGRect(x: 0, y: 0, width: 200, height: 200))

    _ = try await fixture.store.replace(with: second)
    #expect(FileManager.default.fileExists(atPath: second.path))
    let names = try fixture.storedFileNames()
    #expect(names == [NotesGlassBackgroundStore.fileName])
    let source = await fixture.store.loadCropSource()
    #expect(source?.image.width == 300)
    #expect(source?.crop == nil)

    _ = try await fixture.store.crop(to: CGRect(x: 0, y: 0, width: 100, height: 100))
    try await fixture.store.remove()
    #expect(try fixture.storedFileNames().isEmpty)
  }

  @Test func RemoveIsIdempotent() async throws {
    let fixture = BackgroundImageFixture()
    defer { fixture.remove() }

    try await fixture.store.remove()
    #expect(try fixture.storedFileNames().isEmpty)

    let source = try fixture.makeImageFile("photo.png", width: 96, height: 64)
    _ = try await fixture.store.replace(with: source)
    #expect(try fixture.storedFileNames() == [NotesGlassBackgroundStore.fileName])

    try await fixture.store.remove()
    #expect(try fixture.storedFileNames().isEmpty)
    let loaded = await fixture.store.load()
    #expect(loaded == nil)

    try await fixture.store.remove()
  }
}

private enum BackgroundImageFixtureError: Error {
  case imageCreationFailed
  case destinationUnavailable
}

private struct BackgroundImageFixture {
  let rootURL: URL
  let sourceRoot: URL
  let store: NotesGlassBackgroundStore

  init() {
    rootURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("NotesGlassBackground-\(UUID().uuidString)", isDirectory: true)
    sourceRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("NotesGlassBackgroundSources-\(UUID().uuidString)", isDirectory: true)
    store = NotesGlassBackgroundStore(rootURL: rootURL)
  }

  var storedImageURL: URL {
    rootURL.appendingPathComponent(NotesGlassBackgroundStore.fileName, isDirectory: false)
  }

  func reloadedStore() -> NotesGlassBackgroundStore {
    NotesGlassBackgroundStore(rootURL: rootURL)
  }

  func storedFileNames() throws -> [String] {
    guard FileManager.default.fileExists(atPath: rootURL.path) else { return [] }
    return try FileManager.default.contentsOfDirectory(atPath: rootURL.path).sorted()
  }

  func storedImageType() throws -> UTType? {
    guard let source = CGImageSourceCreateWithURL(storedImageURL as CFURL, nil),
      let identifier = CGImageSourceGetType(source) as String?
    else { return nil }
    return UTType(identifier)
  }

  func storedProperties() throws -> [CFString: Any] {
    guard let source = CGImageSourceCreateWithURL(storedImageURL as CFURL, nil),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    else { throw BackgroundImageFixtureError.destinationUnavailable }
    return properties
  }

  func makeImageFile(
    _ name: String,
    width: Int,
    height: Int,
    type: UTType = .png,
    properties: [CFString: Any] = [:]
  ) throws -> URL {
    let url = sourceRoot.appendingPathComponent(name, isDirectory: false)
    try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
    guard let destination = CGImageDestinationCreateWithURL(
      url as CFURL, type.identifier as CFString, 1, nil
    ) else { throw BackgroundImageFixtureError.destinationUnavailable }
    CGImageDestinationAddImage(
      destination,
      try makeImage(width: width, height: height),
      properties as CFDictionary
    )
    guard CGImageDestinationFinalize(destination) else {
      throw BackgroundImageFixtureError.destinationUnavailable
    }
    return url
  }

  func makeTextFile(_ name: String, contents: String) throws -> URL {
    try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
    let url = sourceRoot.appendingPathComponent(name, isDirectory: false)
    try Data(contents.utf8).write(to: url, options: .atomic)
    return url
  }

  func makeSparseFile(_ name: String, byteCount: Int) throws -> URL {
    try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
    let url = sourceRoot.appendingPathComponent(name, isDirectory: false)
    guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
      throw BackgroundImageFixtureError.destinationUnavailable
    }
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    try handle.truncate(atOffset: UInt64(byteCount))
    return url
  }

  func remove() {
    try? FileManager.default.removeItem(at: rootURL)
    try? FileManager.default.removeItem(at: sourceRoot)
  }

  private func makeImage(width: Int, height: Int) throws -> CGImage {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else { throw BackgroundImageFixtureError.imageCreationFailed }
    context.setFillColor(CGColor(red: 0.16, green: 0.34, blue: 0.62, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(red: 0.92, green: 0.72, blue: 0.18, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: max(1, width / 3), height: max(1, height / 3)))
    guard let image = context.makeImage() else {
      throw BackgroundImageFixtureError.imageCreationFailed
    }
    return image
  }
}
