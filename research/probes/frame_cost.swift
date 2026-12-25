// swiftc -O frame_cost.swift -o /tmp/frame_cost && /tmp/frame_cost /path/to/UI-Mate
// In-memory codec microbenchmark. No screen capture, network or image files written.
import Foundation
import ImageIO
import Vision
import CoreGraphics
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("resources")
let files = try ["example_single_step", "example_trajectory"].flatMap {
    try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent($0), includingPropertiesForKeys:nil)
}.filter { $0.pathExtension == "png" }.sorted { $0.path < $1.path }
precondition(files.count == 17)
let rgb = CGColorSpaceCreateDeviceRGB()
func raster(_ image: CGImage, width: Int, height: Int) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                          bytesPerRow: width * 4, space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
    context.interpolationQuality = .medium
    context.draw(image, in: CGRect(x:0, y:0, width:width, height:height))
    return context.makeImage()!
}
func quantile(_ x:[Double],_ p:Double) -> Double { x.sorted()[Int(ceil(Double(x.count)*p))-1] }
let scenes = files.map { url -> CGImage in
    let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
    let img = CGImageSourceCreateImageAtIndex(src,0,nil)!
    precondition(img.width == 1920 && img.height == 1080)
    return raster(img,width:1920,height:1080)
}
func recognize(_ im: CGImage) throws -> Set<String> {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = CommandLine.arguments.contains("--accurate") ? .accurate : .fast
    req.recognitionLanguages = ["en-US"]
    req.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage:im).perform([req])
    let words = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    return Set(words.joined(separator: " ").lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        .filter { $0.count >= 3 }.map(String.init))
}

if CommandLine.arguments.contains("--ocr") {
    print("mode,frames,reference_tokens,matched_tokens,recognized_tokens,ocr_p50_ms,ocr_p95_ms")
    let reference = try scenes.map { try recognize($0) }
    let centers = try scenes.map { try recognize($0.cropping(to:CGRect(x:640,y:360,width:640,height:360))!) }
    for width in [1920,1280,960,640] {
        var ref = 0, matches = 0, all = 0, times = [Double]()
        for (index,img) in scenes.enumerated() {
            try autoreleasepool {
                let scaled = width == 640 ? img.cropping(to:CGRect(x:640,y:360,width:640,height:360))! :
                    (width == 1920 ? img : raster(img,width:width,height:width*9/16))
                let target = width == 640 ? centers[index] : reference[index]
                let buf = NSMutableData()
                let dest = CGImageDestinationCreateWithData(buf,UTType.jpeg.identifier as CFString,1,nil)!
                CGImageDestinationAddImage(dest,scaled,[kCGImageDestinationLossyCompressionQuality:(width == 640 ? 0.8 : 0.6)] as CFDictionary)
                precondition(CGImageDestinationFinalize(dest))
                let src = CGImageSourceCreateWithData(buf,nil)!
                let decoded = CGImageSourceCreateImageAtIndex(src,0,nil)!
                let start = DispatchTime.now().uptimeNanoseconds
                let tokens = try recognize(decoded)
                times.append(Double(DispatchTime.now().uptimeNanoseconds-start)/1e6)
                ref += target.count
                matches += target.intersection(tokens).count
                all += tokens.count
            }
        }
        print("\(width),\(scenes.count),\(ref),\(matches),\(all),\(quantile(times,0.5)),\(quantile(times,0.95))")
    }
    exit(0)
}

print("mode,frames,timed_samples,mean_jpeg_bytes,p50_jpeg_bytes,p95_jpeg_bytes,mean_base64_bytes,encode_p50_ms,encode_p95_ms,b64_p50_ms,b64_p95_ms")
for (label,quality) in [("full1920",0.60),("overview1280",0.60),("overview960",0.60),("center640x360",0.80)] {
    var size=[Double](), time=[Double](), bsize=[Double](), btime=[Double]()
    for run in 0...10 {
        for img in scenes {
            autoreleasepool {
                let start = DispatchTime.now().uptimeNanoseconds
                let shot: CGImage
                switch label {
                case "overview1280": shot=raster(img,width:1280,height:720)
                case "overview960": shot=raster(img,width:960,height:540)
                case "center640x360": shot=img.cropping(to:CGRect(x:640,y:360,width:640,height:360))!
                default: shot=img
                }
                let buf = NSMutableData()
                let dest = CGImageDestinationCreateWithData(buf,UTType.jpeg.identifier as CFString,1,nil)!
                CGImageDestinationAddImage(dest,shot,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
                precondition(CGImageDestinationFinalize(dest))
                let end = DispatchTime.now().uptimeNanoseconds
                let b = buf.base64EncodedData(options: [])
                let end64 = DispatchTime.now().uptimeNanoseconds
                precondition(b.count == ((buf.length + 2) / 3) * 4)
                if run > 0 {
                    time.append(Double(end-start)/1e6)
                    btime.append(Double(end64-end)/1e6)
                    size.append(Double(buf.length))
                    bsize.append(Double(b.count))
                }
            }
        }
    }
    let stats = [size.reduce(0,+)/Double(size.count),quantile(size,0.5),quantile(size,0.95),
        bsize.reduce(0,+)/Double(size.count),quantile(time,0.5),quantile(time,0.95),quantile(btime,0.5),quantile(btime,0.95)]
    print(([label,String(files.count),String(size.count)]+stats.map{String(format:"%.4f",$0)}).joined(separator:","))
}
