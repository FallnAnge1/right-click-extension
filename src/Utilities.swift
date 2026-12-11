import AppKit
import ImageIO
import UniformTypeIdentifiers

private func decodeImage(_ file: URL, longestEdge: Int? = nil) throws -> CGImage {
    guard isSupportedImage(file),
          let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int,
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceCreateThumbnailWithTransform: true,
              kCGImageSourceThumbnailMaxPixelSize: min(longestEdge ?? max(width, height), max(width, height))
          ] as CFDictionary) else {
        throw failure("无法读取图片：" + file.lastPathComponent)
    }
    return image
}

func convertToJPEG(_ file: URL, longestEdge: Int? = nil, quality: Double = 0.9) throws -> URL {
    let image = try decodeImage(file, longestEdge: longestEdge)
    guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
        throw failure("无法转换图片：" + file.lastPathComponent)
    }
    let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(rect)
    context.draw(image, in: rect)
    let data = NSMutableData()
    guard let rendered = context.makeImage(),
          let encoder = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
        throw failure("无法生成 JPG：" + file.lastPathComponent)
    }
    CGImageDestinationAddImage(encoder, rendered, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(encoder) else { throw failure("无法生成 JPG：" + file.lastPathComponent) }
    let base = file.deletingPathExtension()
    let name = base.lastPathComponent + (longestEdge == nil ? "" : "（缩放）") + ".jpg"
    let target = freeURL(base.deletingLastPathComponent().appendingPathComponent(name))
    try (data as Data).write(to: target, options: .withoutOverwriting)
    return target
}

private let sizeKeys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]

private func itemSize(_ url: URL) throws -> Int64 {
    let values = try url.resourceValues(forKeys: sizeKeys)
    if values.isSymbolicLink == true { return Int64(try MoveRecord.info(url).st_size) }
    guard values.isDirectory == true else { return Int64(values.fileSize ?? 0) }
    var walkedError: Error?
    guard let entries = fm.enumerator(at: url, includingPropertiesForKeys: Array(sizeKeys), errorHandler: { _, error in
        walkedError = error
        return false
    }) else { throw failure("无法读取文件夹：" + url.lastPathComponent) }
    var total: Int64 = 0
    for case let entry as URL in entries {
        let metadata = try entry.resourceValues(forKeys: sizeKeys)
        if metadata.isSymbolicLink == true {
            entries.skipDescendants()
            total += Int64(try MoveRecord.info(entry).st_size)
        } else if metadata.isDirectory != true {
            total += Int64(metadata.fileSize ?? 0)
        }
    }
    if let walkedError { throw walkedError }
    return total
}

func totalFileSize(_ files: [URL]) throws -> Int64 {
    try files.reduce(0) { try $0 + itemSize($1) }
}

func fileListTSV(_ files: [URL]) throws -> String {
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.dateFormat = "yyyy-MM-dd HH:mm:ss"
    var lines = ["名称\t大小（字节）\t修改日期"]
    for file in files {
        let trimmed = file.lastPathComponent.components(separatedBy: .newlines.union(.init(charactersIn: "\t"))).joined(separator: " ")
        let name = trimmed.drop(while: \.isWhitespace).first.map { "=+-@".contains($0) } == true ? "'" + trimmed : trimmed
        let modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        lines.append([name, String(try itemSize(file)), modified.map(date.string(from:)) ?? ""].joined(separator: "\t"))
    }
    return lines.joined(separator: "\n")
}


func makeImagePDF(_ files: [URL], in directory: URL) throws -> URL {
    let data = NSMutableData()
    guard let consumer = CGDataConsumer(data: data as CFMutableData),
          let pdf = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw failure("无法创建 PDF。") }
    for file in files {
        let image = try decodeImage(file, longestEdge: 4096)
        var box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let page = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
        pdf.beginPDFPage([kCGPDFContextMediaBox: page] as CFDictionary)
        pdf.setFillColor(CGColor(gray: 1, alpha: 1))
        pdf.fill(box)
        pdf.draw(image, in: box)
        pdf.endPDFPage()
    }
    pdf.closePDF()
    let output = freeURL(directory.appendingPathComponent("图片合并.pdf"))
    try (data as Data).write(to: output, options: .withoutOverwriting)
    return output
}

func appendFinderTag(_ name: String, to files: [URL]) throws {
    for file in files {
        let metadata = try file.resourceValues(forKeys: [.tagNamesKey])
        var tags = metadata.tagNames ?? []
        if tags.contains(name) { continue }
        tags.append(name)
        try (file as NSURL).setResourceValue(tags, forKey: .tagNamesKey)
    }
}
