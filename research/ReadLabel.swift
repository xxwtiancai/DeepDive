import Foundation
import Vision

let req = VNRecognizeTextRequest()
req.recognitionLanguages = ["zh-Hans","en-US"]
req.recognitionLevel = .accurate
let data = FileHandle.standardInput.readDataToEndOfFile()
try VNImageRequestHandler(data: data).perform([req])
let label = CommandLine.arguments[1]
let boxes = (req.results ?? []).filter {
  guard let word = $0.topCandidates(1).first?.string else {return false}
  return word.contains(label)
}
guard boxes.count == 1, let box = boxes.first?.boundingBox else {exit(1)}
print("[\(box.midX*1280),\((1-box.midY)*800)]")
