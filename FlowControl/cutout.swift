// Removes the background from a product photo using macOS's subject detection.
// Usage: cutout <input image> <output.png> [max height px]
import AppKit
import Vision
import CoreImage

let args = CommandLine.arguments
guard args.count >= 3, let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { print("can't read image"); exit(1) }
let maxH = args.count > 3 ? CGFloat(Double(args[3]) ?? 800) : 800

let request = VNGenerateForegroundInstanceMaskRequest()
let handler = VNImageRequestHandler(cgImage: cg)
try handler.perform([request])
guard let result = request.results?.first else { print("no subject found"); exit(1) }
let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: true)
var image = CIImage(cvPixelBuffer: buffer)
let scale = min(1, maxH / image.extent.height)
image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
let ctx = CIContext()
guard let out = ctx.createCGImage(image, from: image.extent) else { print("render failed"); exit(1) }
let rep = NSBitmapImageRep(cgImage: out)
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
print("wrote \(args[2]) \(out.width)x\(out.height)")
