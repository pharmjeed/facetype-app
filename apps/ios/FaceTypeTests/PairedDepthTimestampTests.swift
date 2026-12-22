//
//  PairedDepthTimestampTests.swift
//  The photo's time and its depth map's time reach the upload body as the whole nanoseconds they were read as
//  (PAIRED_AUDIT.md, «Device acceptance»). The server calls a pair verified only when the depth payload's photo
//  time equals the photo's own time digit for digit, so one rounding on the way would refuse every frame.
//
//  What a simulator can show is covered here: the conversion, the clock's name, the sealed JSON and the request
//  body. What only a real iPhone can show is not: which times the synchroniser delivers, on which clock, and
//  whether the photo's two times are equal.
//

import CoreMedia
import XCTest

@testable import FaceType_AI

final class PairedDepthTimestampTests: XCTestCase {
  /// The first whole number a 64-bit float cannot hold (2^53 + 1): it survives only where no float is involved.
  private let beyondDouble: Int64 = 9_007_199_254_740_993

  private func nanoseconds(_ value: Int64, _ timescale: CMTimeScale) -> Int64? {
    FaceTypeClientCameraController.nanoseconds(CMTime(value: value, timescale: timescale))
  }

  // MARK: - CMTime -> nanoseconds

  func testATimeAlreadyInNanosecondsIsKeptAsItIs() {
    XCTAssertEqual(nanoseconds(beyondDouble, 1_000_000_000), beyondDouble)
    XCTAssertEqual(nanoseconds(0, 1_000_000_000), 0)
    XCTAssertEqual(nanoseconds(-beyondDouble, 1_000_000_000), -beyondDouble)
  }

  func testACoarserTimescaleIsScaledExactly() {
    XCTAssertEqual(nanoseconds(1, 600), 1_666_667)
    XCTAssertEqual(nanoseconds(1, 3), 333_333_333)
    XCTAssertEqual(nanoseconds(2, 3), 666_666_667)
    XCTAssertEqual(nanoseconds(123_456_789, 1_000_000), 123_456_789_000)
  }

  func testAFinerTimescaleRoundsHalfAwayFromZero() {
    XCTAssertEqual(nanoseconds(1, 2_000_000_000), 1)
    XCTAssertEqual(nanoseconds(-1, 2_000_000_000), -1)
  }

  func testATimeThatIsNotANumberHasNoNanoseconds() {
    for time in [CMTime.invalid, .indefinite, .positiveInfinity, .negativeInfinity] {
      XCTAssertNil(FaceTypeClientCameraController.nanoseconds(time))
    }
  }

  func testTheSameTimeGivesTheSameNanosecondsWhicheverFieldItIsWrittenTo() {
    // `sensor_ts_ns` and `depth.video_timestamp_ns` are the same conversion; of one CMTime they are one number.
    let time = CMTime(value: 987_654_321, timescale: 240_000)
    XCTAssertEqual(
      FaceTypeClientCameraController.nanoseconds(time),
      CMTimeConvertScale(time, timescale: 1_000_000_000, method: .default).value)
  }

  // MARK: - the clock's name

  func testTheHostTimeClockIsNamed() {
    XCTAssertEqual(FaceTypeClientCameraController.clockName(CMClockGetHostTimeClock()), "host_time")
  }

  func testNoClockHasNoName() {
    XCTAssertNil(FaceTypeClientCameraController.clockName(nil))
  }

  // MARK: - the depth payload's times

  func testTheTimesAreWrittenAsIntegersWithTheirClock() {
    let times = FaceTypeClientDepth.times(
      timestampNs: beyondDouble + 2, videoTimestampNs: beyondDouble, clock: "host_time")
    XCTAssertEqual(Set(times.keys), ["timestamp_ns", "video_timestamp_ns", "timestamp_clock"])
    XCTAssertEqual((times["timestamp_ns"] as? NSNumber)?.int64Value, beyondDouble + 2)
    XCTAssertEqual((times["video_timestamp_ns"] as? NSNumber)?.int64Value, beyondDouble)
    XCTAssertEqual(times["timestamp_clock"] as? String, "host_time")
  }

  func testWhatWasNotDeliveredIsNull() {
    let times = FaceTypeClientDepth.times(timestampNs: nil, videoTimestampNs: nil, clock: nil)
    XCTAssertEqual(Set(times.keys), ["timestamp_ns", "video_timestamp_ns", "timestamp_clock"])
    for key in times.keys { XCTAssertTrue(times[key] is NSNull, key) }
  }

  // MARK: - sealed JSON -> request body

  private func frameMeta() -> [String: Any] {
    [
      "sensor_ts_ns": NSNumber(value: beyondDouble),
      "ts_monotonic_ns": NSNumber(value: UInt64(beyondDouble) + 4),
      "depth": FaceTypeClientDepth.times(
        timestampNs: beyondDouble + 2, videoTimestampNs: beyondDouble, clock: "host_time"),
    ]
  }

  func testTheSealedMetadataHoldsEveryDigit() throws {
    let sealed = try XCTUnwrap(FaceTypeClientSpool.encodeMeta(frameMeta()))
    let text = try XCTUnwrap(String(data: sealed, encoding: .utf8))
    XCTAssertTrue(text.contains("\"sensor_ts_ns\":9007199254740993"), text)
    XCTAssertTrue(text.contains("\"video_timestamp_ns\":9007199254740993"), text)
    XCTAssertTrue(text.contains("\"timestamp_ns\":9007199254740995"), text)
    XCTAssertTrue(text.contains("\"ts_monotonic_ns\":9007199254740997"), text)
    XCTAssertTrue(text.contains("\"timestamp_clock\":\"host_time\""), text)
  }

  func testTheTimesReadBackFromTheSpoolAreTheOnesWritten() throws {
    let sealed = try XCTUnwrap(FaceTypeClientSpool.encodeMeta(frameMeta()))
    let opened = try XCTUnwrap(FaceTypeClientSpool.decodeMeta(sealed))
    let depth = try XCTUnwrap(opened["depth"] as? [String: Any])
    XCTAssertEqual((opened["sensor_ts_ns"] as? NSNumber)?.int64Value, beyondDouble)
    XCTAssertEqual((depth["video_timestamp_ns"] as? NSNumber)?.int64Value, beyondDouble)
    XCTAssertEqual((depth["timestamp_ns"] as? NSNumber)?.int64Value, beyondDouble + 2)
    XCTAssertEqual(depth["timestamp_clock"] as? String, "host_time")
  }

  func testTheUploadBodyHoldsEveryDigit() throws {
    // `ClientAPI.completeFrame` sends `["meta": meta]` through JSONSerialization, with the metadata as the spool
    // returned it.
    let sealed = try XCTUnwrap(FaceTypeClientSpool.encodeMeta(frameMeta()))
    let opened = try XCTUnwrap(FaceTypeClientSpool.decodeMeta(sealed))
    let body = try JSONSerialization.data(withJSONObject: ["meta": opened], options: [])
    let text = try XCTUnwrap(String(data: body, encoding: .utf8))
    XCTAssertTrue(text.contains("\"sensor_ts_ns\":9007199254740993"), text)
    XCTAssertTrue(text.contains("\"video_timestamp_ns\":9007199254740993"), text)
    XCTAssertTrue(text.contains("\"timestamp_ns\":9007199254740995"), text)
    XCTAssertFalse(text.contains("e+"), "a time was written as a floating-point number: \(text)")
  }

  func testTimesThatWereNotDeliveredStayNullThroughTheSpool() throws {
    let meta: [String: Any] = [
      "sensor_ts_ns": NSNull(),
      "depth": FaceTypeClientDepth.times(timestampNs: nil, videoTimestampNs: nil, clock: nil),
    ]
    let opened = try XCTUnwrap(FaceTypeClientSpool.decodeMeta(try XCTUnwrap(FaceTypeClientSpool.encodeMeta(meta))))
    let depth = try XCTUnwrap(opened["depth"] as? [String: Any])
    XCTAssertTrue(opened["sensor_ts_ns"] is NSNull)
    for key in ["timestamp_ns", "video_timestamp_ns", "timestamp_clock"] { XCTAssertTrue(depth[key] is NSNull, key) }
  }

  func testMetadataThatIsNotJSONIsNotSealed() {
    XCTAssertNil(FaceTypeClientSpool.encodeMeta(["sharpness": Double.nan]))
  }

  // MARK: - the passage the metadata must never take

  func testAFloatingPointPassageWouldLoseTheTime() {
    // `JSONValue` keeps every number as a Double. Frame metadata never goes through it (the spool and the upload
    // use JSONSerialization on the dictionary itself); this is what would happen to a time if it did.
    let through = JSONValue(any: NSNumber(value: beyondDouble)).any
    XCTAssertNotEqual((through as? NSNumber)?.int64Value, beyondDouble)
  }
}
