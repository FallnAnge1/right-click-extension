import Vision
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
    let scratch = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: directory, create: true)
    defer { try? fm.removeItem(at: scratch) }
    let temporary = scratch.appendingPathComponent("merged.pdf")
    guard let pdf = CGContext(temporary as CFURL, mediaBox: nil, nil) else { throw failure("无法创建 PDF。") }
    for file in files {
        try autoreleasepool {
            let image = try decodeImage(file, longestEdge: 4096)
            var box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            let page = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            pdf.beginPDFPage([kCGPDFContextMediaBox: page] as CFDictionary)
            pdf.setFillColor(CGColor(gray: 1, alpha: 1))
            pdf.fill(box)
            pdf.draw(image, in: box)
            pdf.endPDFPage()
        }
    }
    pdf.closePDF()
    let output = freeURL(directory.appendingPathComponent("图片合并.pdf"))
    try fm.moveItem(at: temporary, to: output)
    return output
}

func recognizeText(_ files: [URL]) throws -> String {
    var pages: [String] = []
    for file in files {
        let text = try autoreleasepool { () -> String in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            request.usesLanguageCorrection = true
            let image = try decodeImage(file, longestEdge: 5000)
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
        if !text.isEmpty { pages.append(text) }
    }
    guard !pages.isEmpty else { throw failure("图片中没有识别到文字。") }
    return pages.joined(separator: "\n\n")
}

func limitedJPEG(_ file: URL, kilobytes: Int) throws -> URL {
    guard (10...100000).contains(kilobytes) else { throw failure("请输入 10 至 100000 KB。") }
    var edge = 6000
    while edge >= 32 {
        let image = try decodeImage(file, longestEdge: edge)
        let bitmap = NSBitmapImageRep(cgImage: image)
        var best: Data?
        var low = 0.18
        var high = 0.98
        for _ in 0..<7 {
            let quality = (low + high) / 2
            guard let data = autoreleasepool(invoking: { bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality]) }) else {
                throw failure("无法编码 JPG。")
            }
            if data.count <= kilobytes * 1000 {
                best = data
                low = quality
            } else { high = quality }
        }
        if let best {
            let output = freeURL(file.deletingLastPathComponent().appendingPathComponent(file.deletingPathExtension().lastPathComponent + "（压缩）.jpg"))
            try best.write(to: output, options: .withoutOverwriting)
            return output
        }
        edge = max(image.width, image.height) * 3 / 4
    }
    throw failure("无法达到指定大小，请提高上限。")
}

func stitchImages(_ files: [URL], in directory: URL, horizontal: Bool) throws -> URL {
    guard files.count >= 2 else { throw failure("请至少选择两张图片。") }
    // Probe dimensions one image at a time to bound peak memory.
    var length = 0
    var breadth = 0
    for file in files {
        let image = try autoreleasepool { try decodeImage(file, longestEdge: 10000) }
        length += horizontal ? image.width : image.height
        breadth = max(breadth, horizontal ? image.height : image.width)
        guard length <= 60000, length * breadth <= 60000000 else { throw failure("拼接尺寸过大，请减少图片或先缩放。") }
    }
    let width = horizontal ? length : breadth
    let height = horizontal ? breadth : length
    guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw failure("无法创建画布。") }
    canvas.setFillColor(CGColor(gray: 1, alpha: 1))
    canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
    var offset = 0
    for file in files {
        let image = try autoreleasepool { try decodeImage(file, longestEdge: 10000) }
        let x = horizontal ? offset : (width - image.width) / 2
        let y = horizontal ? (height - image.height) / 2 : height - offset - image.height
        canvas.draw(image, in: CGRect(x: x, y: y, width: image.width, height: image.height))
        offset += horizontal ? image.width : image.height
    }
    guard let image = canvas.makeImage(),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw failure("无法保存拼接图片。") }
    let output = freeURL(directory.appendingPathComponent("拼接图片.png"))
    try data.write(to: output, options: .withoutOverwriting)
    return output
}

enum PictureFormat: String, CaseIterable {
    case jpg, png, heic, webp, tiff
}

func convertedPicture(_ file: URL, to format: PictureFormat) throws -> URL {
    guard let src = CGImageSourceCreateWithURL(file as CFURL,nil),
          CGImageSourceGetCount(src) == 1 else { throw failure("仅支持单帧静态图片") }
    if format == .jpg { return try convertToJPEG(file) }
    let image = try decodeImage(file)
    let data = NSMutableData()
    if format == .webp {
        let w = image.width, h = image.height
        guard w <= 16383, h <= 16383,
              let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                  space:CGColorSpace(name:CGColorSpace.sRGB)!,
                  bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let bytes = ctx.data?.assumingMemoryBound(to:UInt8.self) else { throw failure("WebP 图片尺寸过大") }
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        try withExtendedLifetime(ctx) {
            for i in stride(from:0,to:w*h*4,by:4) {
                let a = Int(bytes[i+3])
                if a > 0 && a < 255 {
                    for j in i...i+2 { bytes[j] = UInt8(clamping:(Int(bytes[j])*255+a/2)/a) }
                }
            }
            var output: UnsafeMutablePointer<UInt8>?
            let length = WebPEncodeLosslessRGBA(bytes,Int32(w),Int32(h),Int32(w*4),&output)
            guard length > 0, let output else { throw failure("WebP 编码失败") }
            defer { WebPFree(output) }
            data.append(output,length:length)
        }
    } else {
        let type: UTType = format == .png ? .png : format == .heic ? .heic : .tiff
        guard let encoder = CGImageDestinationCreateWithData(data,type.identifier as CFString,1,nil) else {
            throw failure("系统不支持此格式")
        }
        CGImageDestinationAddImage(encoder,image,[kCGImageDestinationLossyCompressionQuality:0.92] as CFDictionary)
        guard CGImageDestinationFinalize(encoder) else { throw failure("图片编码失败") }
    }
    let target = freeURL(file.deletingPathExtension().appendingPathExtension(format.rawValue))
    try (data as Data).write(to:target,options:.withoutOverwriting)
    return target
}
