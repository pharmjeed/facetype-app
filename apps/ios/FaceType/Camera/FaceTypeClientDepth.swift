//
//  FaceTypeClientDepth.swift
//  FaceType AI — the owner's depth experiment (ADR-027).
//
//  Packs one AVFoundation depth map (the public `AVCaptureDepthDataOutput` of
//  the front TrueDepth camera) into the frame's metadata, exactly as it was
//  delivered: nothing is rotated, cropped, filled or smoothed here, so the
//  analysis can decide all of that from what is recorded beside it.
//
//  This is the depth stream any app may read. It is not Face ID: no template,
//  no LocalAuthentication, no Secure Enclave, no ARKit (FT-00 §3).
//

import AVFoundation
import CoreVideo
import Foundation

enum FaceTypeClientDepth {
  /// Largest base64 text of one depth map kept at full resolution; above it every second sample is kept.
  /// The server stores a frame's metadata up to 512 KiB (`MAX_FRAME_META_BYTES`).
  static let maxFullResolutionBase64 = 300_000

  /// The depth map as millimetres (unsigned 16-bit, little-endian, row by row, 0 = no reading), raw DEFLATE,
  /// base64; with its size, how it was delivered and the camera calibration that came with it.
  static func payload(_ depth: AVDepthData, rotationDeg: Double?, mirrored: Bool?) -> [String: Any] {
    let original = depth.depthDataType
    let metres = original == kCVPixelFormatType_DepthFloat32
      ? depth : depth.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
    let map = metres.depthDataMap
    var out: [String: Any] = [
      "source": "avfoundation_depth_data_output",
      "original_type": fourCC(original),
      "native_width": CVPixelBufferGetWidth(map),
      "native_height": CVPixelBufferGetHeight(map),
      "filtered": metres.isDepthDataFiltered,
      "accuracy": metres.depthDataAccuracy == .absolute ? "absolute" : "relative",
      "quality": metres.depthDataQuality == .high ? "high" : "low",
      "rotation_deg": rotationDeg.map { $0 as Any } ?? NSNull(),
      "mirrored": mirrored.map { $0 as Any } ?? NSNull(),
      "unit": "mm_u16_le",
    ]
    if let calibration = metres.cameraCalibrationData {
      let k = calibration.intrinsicMatrix
      var record: [String: Any] = [
        "fx": Double(k.columns.0.x), "fy": Double(k.columns.1.y),
        "cx": Double(k.columns.2.x), "cy": Double(k.columns.2.y),
        "reference_width": Double(calibration.intrinsicMatrixReferenceDimensions.width),
        "reference_height": Double(calibration.intrinsicMatrixReferenceDimensions.height),
        "pixel_size_mm": Double(calibration.pixelSize),
      ]
      // The map is delivered with the lens's radial distortion still in it (Apple: "nonrectilinear").
      // The tables that undo it are recorded exactly as delivered; the analysis applies them, not the phone.
      let centre = calibration.lensDistortionCenter
      record["lens_distortion_center_x"] = Double(centre.x)
      record["lens_distortion_center_y"] = Double(centre.y)
      record["lens_distortion_lookup"] = floats(calibration.lensDistortionLookupTable).map { $0 as Any } ?? NSNull()
      record["inverse_lens_distortion_lookup"] =
        floats(calibration.inverseLensDistortionLookupTable).map { $0 as Any } ?? NSNull()
      out["calibration"] = record
    } else {
      out["calibration"] = NSNull()
    }
    for step in [1, 2, 4] {
      guard let packed = pack(map, step: step) else { break }
      if step < 4, packed.text.count > maxFullResolutionBase64 { continue }
      out["step"] = step
      out["width"] = packed.width
      out["height"] = packed.height
      out["encoding"] = packed.deflated ? "deflate_raw+base64" : "base64"
      out["data"] = packed.text
      out["valid_frac"] = packed.validFrac
      return out
    }
    out["data"] = NSNull()
    out["data_missing_reason"] = "depth_map_not_readable"
    return out
  }

  /// Median of the finite readings in the middle tenth of the map, in centimetres: the live «العمق» reading.
  static func centreCm(_ depth: AVDepthData) -> Double? {
    let metres = depth.depthDataType == kCVPixelFormatType_DepthFloat32
      ? depth : depth.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
    let map = metres.depthDataMap
    guard CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
    let width = CVPixelBufferGetWidth(map)
    let height = CVPixelBufferGetHeight(map)
    let rowBytes = CVPixelBufferGetBytesPerRow(map)
    guard width >= 20, height >= 20 else { return nil }
    var values: [Float32] = []
    let x0 = width * 9 / 20
    let x1 = width * 11 / 20
    let y0 = height * 9 / 20
    let y1 = height * 11 / 20
    var y = y0
    while y < y1 {
      let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
      var x = x0
      while x < x1 {
        let v = row[x]
        if v.isFinite, v > 0 { values.append(v) }
        x += 2
      }
      y += 2
    }
    guard values.count >= 8 else { return nil }
    values.sort()
    return Double(values[values.count / 2]) * 100
  }

  private struct Packed {
    let text: String
    let width: Int
    let height: Int
    let deflated: Bool
    let validFrac: Double
  }

  private static func pack(_ map: CVPixelBuffer, step: Int) -> Packed? {
    guard CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
    let width = CVPixelBufferGetWidth(map)
    let height = CVPixelBufferGetHeight(map)
    let rowBytes = CVPixelBufferGetBytesPerRow(map)
    guard width > 0, height > 0 else { return nil }
    let outWidth = (width + step - 1) / step
    let outHeight = (height + step - 1) / step
    var raw = Data(count: outWidth * outHeight * 2)
    var valid = 0
    raw.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
      var o = 0
      var y = 0
      while y < height {
        let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float32.self)
        var x = 0
        while x < width {
          let metres = row[x]
          var mm: UInt16 = 0
          if metres.isFinite, metres > 0 {
            let value = (metres * 1000).rounded()
            if value >= 1, value <= 65535 {
              mm = UInt16(value)
              valid += 1
            }
          }
          buffer[o] = UInt8(mm & 0xFF)
          buffer[o + 1] = UInt8(mm >> 8)
          o += 2
          x += step
        }
        y += step
      }
    }
    let validFrac = Double(valid) / Double(outWidth * outHeight)
    if let deflated = try? (raw as NSData).compressed(using: .zlib) as Data, !deflated.isEmpty {
      return Packed(
        text: deflated.base64EncodedString(), width: outWidth, height: outHeight, deflated: true, validFrac: validFrac)
    }
    return Packed(text: raw.base64EncodedString(), width: outWidth, height: outHeight, deflated: false, validFrac: validFrac)
  }

  /// A calibration table (32-bit floats, as AVFoundation hands it over) as plain numbers; nil when absent,
  /// malformed, not finite or implausibly long.
  static func floats(_ table: Data?) -> [Double]? {
    guard let table, !table.isEmpty, table.count % 4 == 0, table.count <= 4 * 1024 else { return nil }
    var values = [Float32](repeating: 0, count: table.count / 4)
    _ = values.withUnsafeMutableBytes { table.copyBytes(to: $0) }
    guard values.allSatisfy({ $0.isFinite }) else { return nil }
    return values.map(Double.init)
  }

  private static func fourCC(_ code: OSType) -> String {
    let bytes = [UInt8(code >> 24 & 0xFF), UInt8(code >> 16 & 0xFF), UInt8(code >> 8 & 0xFF), UInt8(code & 0xFF)]
    return String(bytes: bytes, encoding: .ascii) ?? String(code)
  }
}
