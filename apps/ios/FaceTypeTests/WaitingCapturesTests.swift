//
//  WaitingCapturesTests.swift
//  ADR-036: the next capture is taken while earlier ones are still being sent. They wait on the phone, are sent
//  oldest first, and nothing of theirs is deleted before the server has it.
//

import XCTest

@testable import FaceType_AI

private final class QueueServer: SpoolAPI, SpoolCamera, @unchecked Sendable {
  private let lock = NSLock()
  private var isOnline = false
  private var createdIds: [String] = []
  private var stored: Set<String> = []
  private var sentIds: [String] = []

  private func locked<T>(_ body: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }

  var online: Bool {
    get { locked { isOnline } }
    set { locked { isOnline = newValue } }
  }
  var created: [String] { locked { createdIds } }
  var sent: [String] { locked { sentIds } }
  var onPhone: Set<String> { locked { stored } }
  func store(_ ids: [String]) { locked { stored.formUnion(ids) } }

  func createCapture(_ body: [String: Any], idempotencyKey: String) async throws -> CaptureCreated {
    locked { if !createdIds.contains(idempotencyKey) { createdIds.append(idempotencyKey) } }
    let frames = (body["frames"] as? [[String: Any]] ?? []).compactMap { $0["index"] as? Int }.map {
      FrameUploadTarget(index: $0, completed: false, upload_url: "https://invalid.invalid", method: "PUT", headers: [:],
                        expires_at: "2099-01-01T00:00:00Z")
    }
    return CaptureCreated(capture_id: "server-" + idempotencyKey, status: "uploading", frames: frames)
  }
  func renewFrameUpload(captureId: String, index: Int) async throws -> FrameUploadTarget {
    FrameUploadTarget(index: index, completed: false, upload_url: "https://invalid.invalid", method: "PUT", headers: [:],
                      expires_at: "2099-01-01T00:00:00Z")
  }
  func completeFrame(captureId: String, index: Int, meta: [String: Any]) async throws {}
  func finalizeCapture(captureId: String) async throws -> CaptureView { CaptureView(id: captureId, status: "checking") }
  func getCapture(captureId: String) async throws -> CaptureView { CaptureView(id: captureId, status: "checking") }
  func postAttempt(_ telemetry: [String: Any]) async throws {}

  func uploadFrame(id: String, url: String, headers: [String: String]) async throws -> Int {
    guard online else { throw SpoolNativeError(code: "network") }
    locked { sentIds.append(id) }
    return 200
  }
  func deleteFrames(_ ids: [String]) { locked { stored.subtract(ids) } }
  func listSpool() throws -> [(id: String, createdAtMs: Double)] {
    let now = Date().timeIntervalSince1970 * 1000
    return onPhone.map { (id: $0, createdAtMs: now) }
  }
  func frameMeta(id: String) -> [String: Any]? { onPhone.contains(id) ? [:] : nil }
}

final class WaitingCapturesTests: XCTestCase {
  private func file(_ name: String) -> ProtectedFile {
    let f = ProtectedFile(name: "waiting-test-\(UUID().uuidString)-\(name).json")
    addTeardownBlock { f.remove() }
    return f
  }

  private func take(_ r: SpoolRunner, _ server: QueueServer, _ id: String) async throws -> String {
    server.store([id])
    let frame = BurstFrameRecord(id: id, width: 1, height: 1, sha256: String(repeating: "a", count: 64), bytes: 1)
    return try await r.enqueue(frames: [frame], attempt: 1, device: [:], camera: [:], telemetry: nil).clientCaptureId
  }

  private func runner(_ server: QueueServer) async -> SpoolRunner {
    let r = SpoolRunner(
      api: server, camera: server, manifestFile: file("manifest"), parkedFile: file("parked"),
      waitingFile: file("waiting"), queue: AttemptQueue(file: file("attempts")), gateHash: "h",
      protocolVersion: "capture-spec-v2", protectedData: { true })
    await r.bindAccount("a")
    return r
  }

  func testCapturesTakenDuringAnUploadAreKeptAndSentInOrder() async throws {
    let server = QueueServer()
    let r = await runner(server)
    let first = try await take(r, server, "f1")
    let stuck = await r.runOnce()
    XCTAssertEqual(stuck.manifest?.stage, .uploading)
    let second = try await take(r, server, "f2")
    let third = try await take(r, server, "f3")
    var waiting = await r.waitingCount()
    XCTAssertEqual(waiting, 2)
    // The clean-up at the next start keeps the frames of the waiting captures.
    let orphans = await r.cleanupOrphans()
    XCTAssertEqual(orphans, 0)
    XCTAssertEqual(server.onPhone, ["f1", "f2", "f3"])

    server.online = true
    let outcome = await r.runOnce()
    XCTAssertEqual(server.created, [first, second, third])
    XCTAssertEqual(server.sent, ["f1", "f2", "f3"])
    XCTAssertEqual(outcome.manifest?.clientCaptureId, third)
    XCTAssertEqual(outcome.manifest?.stage, .checking)
    waiting = await r.waitingCount()
    XCTAssertEqual(waiting, 0)
    let parked = await r.parkedCount()
    XCTAssertEqual(parked, 2)
    XCTAssertTrue(server.onPhone.isEmpty)
  }

  /// ADR-037: what is left counts every capture on the phone; a locked phone is unknown, never «nothing left».
  func testWhatIsLeftCoversTheWaitingCapturesAndIsUnknownWhileLocked() async throws {
    let server = QueueServer()
    let r = await runner(server)
    var left = await r.unsentUnits()
    XCTAssertEqual(left, 0)
    _ = try await take(r, server, "f1")
    _ = try await take(r, server, "f2")
    left = await r.unsentUnits()
    XCTAssertEqual(left, 6)
    server.online = true
    _ = await r.runOnce()
    left = await r.unsentUnits()
    XCTAssertEqual(left, 0)

    let locked = SpoolRunner(
      api: server, camera: server, manifestFile: file("manifest"), queue: AttemptQueue(file: file("attempts")),
      gateHash: "h", protocolVersion: "capture-spec-v2", protectedData: { false })
    await locked.bindAccount("a")
    left = await locked.unsentUnits()
    XCTAssertNil(left)
  }

  func testTheNumberWaitingIsBounded() async throws {
    let server = QueueServer()
    let r = await runner(server)
    for i in 0...SpoolRunner.maxWaiting { _ = try await take(r, server, "f\(i)") }
    do {
      _ = try await take(r, server, "one-too-many")
      XCTFail("accepted more than the phone may hold")
    } catch let error as SpoolNativeError {
      XCTAssertEqual(error.code, "capture_in_flight")
    }
  }

  func testLeavingTheAccountDeletesTheWaitingFrames() async throws {
    let server = QueueServer()
    let r = await runner(server)
    _ = try await take(r, server, "f1")
    _ = try await take(r, server, "f2")
    await r.discard(keepTelemetry: true)
    XCTAssertTrue(server.onPhone.isEmpty)
    let waiting = await r.waitingCount()
    XCTAssertEqual(waiting, 0)
  }
}
