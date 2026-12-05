import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum NotesGlassBackgroundStoreError: Error, Equatable {
  case nonLocalSource
  case unsupportedImage
  case imageTooLarge
  case importFailed
  case removeFailed
}

actor NotesGlassBackgroundStore {
  nonisolated static let fileName = "notes-glass-background.png"
  nonisolated static let maximumImageEdge = 2_048
  nonisolated static let maximumSourceBytes = 100 * 1_024 * 1_024
  nonisolated static let maximumPixelCount = 50_000_000

  nonisolated let rootURL: URL
  nonisolated let imageURL: URL

  init(rootURL: URL) {
    let standardizedRoot = rootURL.standardizedFileURL
    self.rootURL = standardizedRoot
    imageURL = standardizedRoot.appendingPathComponent(Self.fileName, isDirectory: false)
  }

  func load() -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(
      imageURL as CFURL,
      [kCGImageSourceShouldCache: false] as CFDictionary
    ) else { return nil }
    return Self.decodedImage(from: source)
  }

  func replace(with sourceURL: URL) throws -> CGImage {
    guard sourceURL.isFileURL else { throw NotesGlassBackgroundStoreError.nonLocalSource }
    let didAccess = sourceURL.startAccessingSecurityScopedResource()
    defer {
      if didAccess {
        sourceURL.stopAccessingSecurityScopedResource()
      }
    }

    let data = try sourceData(at: sourceURL)
    guard let image = Self.normalizedImage(from: data) else {
      throw NotesGlassBackgroundStoreError.unsupportedImage
    }
    guard let png = Self.pngData(for: image) else {
      throw NotesGlassBackgroundStoreError.importFailed
    }
    do {
      try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
      try png.write(to: imageURL, options: .atomic)
    } catch {
      throw NotesGlassBackgroundStoreError.importFailed
    }
    return image
  }

  func remove() throws {
    guard FileManager.default.fileExists(atPath: imageURL.path) else { return }
    do {
      try FileManager.default.removeItem(at: imageURL)
    } catch CocoaError.fileNoSuchFile {
      return
    } catch {
      throw NotesGlassBackgroundStoreError.removeFailed
    }
  }

  private func sourceData(at url: URL) throws -> Data {
    let values: URLResourceValues
    do {
      values = try url.resourceValues(forKeys: [
        .isRegularFileKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
      ])
    } catch {
      throw NotesGlassBackgroundStoreError.unsupportedImage
    }
    guard values.isRegularFile == true, values.isSymbolicLink != true,
      let fileSize = values.fileSize, fileSize > 0
    else {
      throw NotesGlassBackgroundStoreError.unsupportedImage
    }
    guard fileSize <= Self.maximumSourceBytes else {
      throw NotesGlassBackgroundStoreError.imageTooLarge
    }
    let data: Data
    do {
      data = try Data(contentsOf: url, options: .mappedIfSafe)
    } catch {
      throw NotesGlassBackgroundStoreError.unsupportedImage
    }
    guard data.count <= Self.maximumSourceBytes else {
      throw NotesGlassBackgroundStoreError.imageTooLarge
    }
    return data
  }

  private static func normalizedImage(from data: Data) -> CGImage? {
    guard let source = CGImageSourceCreateWithData(
      data as CFData,
      [kCGImageSourceShouldCache: false] as CFDictionary
    ),
      let typeIdentifier = CGImageSourceGetType(source) as String?,
      let type = UTType(typeIdentifier),
      type.conforms(to: .image),
      !type.conforms(to: .svg),
      let dimensions = pixelDimensions(of: source)
    else { return nil }
    let longestEdge = max(dimensions.width, dimensions.height)
    return CGImageSourceCreateThumbnailAtIndex(
      source, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: min(longestEdge, maximumImageEdge),
      ] as CFDictionary
    )
  }

  private static func decodedImage(from source: CGImageSource) -> CGImage? {
    guard let typeIdentifier = CGImageSourceGetType(source) as String?,
      let type = UTType(typeIdentifier),
      type.conforms(to: .png),
      let dimensions = pixelDimensions(of: source),
      max(dimensions.width, dimensions.height) <= maximumImageEdge
    else { return nil }
    return CGImageSourceCreateImageAtIndex(
      source, 0,
      [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
    )
  }

  private static func pixelDimensions(of source: CGImageSource) -> (width: Int, height: Int)? {
    guard CGImageSourceGetCount(source) > 0,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
      let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
      width > 0, height > 0, width <= maximumPixelCount / height
    else { return nil }
    return (width, height)
  }

  private static func pngData(for image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(
      data,
      UTType.png.identifier as CFString,
      1,
      nil
    ) else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
  }
}
