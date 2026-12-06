//
//  CaptureOfferTests.swift
//  When «التصوير» offers the camera (build 12, owner 2026-11-26 «ارجع الكاميرا لي لنجرب عليها»), and when the
//  app keeps a burst going after the person leaves it.
//

import XCTest

@testable import FaceType_AI

final class CaptureOfferTests: XCTestCase {
  func testCameraIsOfferedUnlessABurstIsOnItsWay() {
    for key in ["status.none", "status.needs_more", "status.needs_retake", "status.unknown", "status.complete",
                "status.stored"] {
      XCTAssertTrue(ProfileStatus.offersCamera(key), key)
    }
    for key in ["status.received", "status.uploading", "status.checking", "status.measuring",
                "status.queued_offline"] {
      XCTAssertFalse(ProfileStatus.offersCamera(key), key)
    }
  }

  func testOnlyCompleteOrStoredPhotosAreDone() {
    XCTAssertTrue(ProfileStatus.isDone("status.complete"))
    XCTAssertTrue(ProfileStatus.isDone("status.stored"))
    for key in ["status.none", "status.needs_more", "status.checking", "status.measuring", "status.received"] {
      XCTAssertFalse(ProfileStatus.isDone(key), key)
    }
  }

  /// Every status the server can send maps to a key the rule knows, and the build-12 strings exist in both
  /// languages.
  func testEveryServerStatusHasAKnownKey() {
    let all: [CaptureStatus] = [.uploading, .checking, .received, .stored, .needs_retake, .measuring, .needs_more,
                                .complete]
    for status in all {
      let key = "status.\(status.rawValue)"
      XCTAssertNotEqual(s(key), key, "missing string for \(key)")
    }
    for key in ["capture.again", "account.title", "account.sign_out", "account.delete", "account.delete_title",
                "account.delete_body", "account.delete_confirm", "account.delete_failed", "account.deleted"] {
      for lang in [Lang.ar, .en] {
        XCTAssertNotEqual(L10n.s(key, language: lang), key, "missing \(lang) string for \(key)")
      }
    }
  }

  // MARK: the five captures (ADR-020, owner 2026-12-06)

  func testTheFiveCapturesAreCountedFromTheServerAndThisScreen() {
    func summary(_ complete: Int?, _ target: Int?) -> CaptureSummary {
      CaptureSummary(count: 9, last_at: nil, latest_status: "complete", next_repeat_due_at: nil,
                     complete_count: complete, adopt_target: target)
    }
    // An older server reports neither number: no count is shown and the screen behaves as before.
    XCTAssertNil(FiveCaptures.progress(summary(nil, nil), baseline: 0, completedHere: 0))
    XCTAssertNil(FiveCaptures.progress(nil, baseline: 0, completedHere: 0))
    XCTAssertNil(FiveCaptures.progress(summary(2, 0), baseline: 0, completedHere: 0))
    // The server's count, or what completed on this screen while `me` is still being refreshed.
    XCTAssertEqual(FiveCaptures.progress(summary(2, 5), baseline: 2, completedHere: 0),
                   FiveCaptures.Progress(done: 2, target: 5))
    XCTAssertEqual(FiveCaptures.progress(summary(2, 5), baseline: 2, completedHere: 1)?.done, 3)
    XCTAssertEqual(FiveCaptures.progress(summary(3, 5), baseline: 2, completedHere: 1)?.done, 3)
    let third = FiveCaptures.Progress(done: 2, target: 5)
    XCTAssertFalse(third.finished)
    XCTAssertEqual(third.next, 3)
    // Never above the target, and finished from the fifth on.
    let all = FiveCaptures.progress(summary(7, 5), baseline: 7, completedHere: 1)
    XCTAssertEqual(all, FiveCaptures.Progress(done: 5, target: 5))
    XCTAssertEqual(all?.finished, true)
    XCTAssertEqual(all?.next, 5)
  }

  func testTheCaptureSummaryReadsTheCountsAndToleratesAnOlderServer() throws {
    let new = Data(#"{"count": 3, "last_at": null, "latest_status": "complete", "next_repeat_due_at": null, "complete_count": 2, "adopt_target": 5}"#.utf8)
    let read = try JSONDecoder().decode(CaptureSummary.self, from: new)
    XCTAssertEqual(read.complete_count, 2)
    XCTAssertEqual(read.adopt_target, 5)
    let old = Data(#"{"count": 3, "last_at": null, "latest_status": "complete", "next_repeat_due_at": null}"#.utf8)
    let before = try JSONDecoder().decode(CaptureSummary.self, from: old)
    XCTAssertNil(before.complete_count)
    XCTAssertNil(before.adopt_target)
  }

  func testTheFiveCaptureStringsExistInBothLanguagesAndFillTheirNumbers() {
    for key in ["tips.five", "complete.progress", "complete.next_tip", "complete.next", "complete.all_body",
                "profile.capture_progress", "admin.adopt_title", "admin.adopt_adopted", "admin.adopt_provisional",
                "admin.adopt_note"] {
      for lang in [Lang.ar, .en] {
        XCTAssertNotEqual(L10n.s(key, language: lang), key, "missing \(lang) string for \(key)")
      }
    }
    for lang in [Lang.ar, .en] {
      let text = L10n.s("complete.progress", ["done": 2, "target": 5], language: lang)
      XCTAssertTrue(text.contains("2") && text.contains("5") && !text.contains("{"), text)
    }
  }

  private func manifest(_ stage: SpoolStage) -> SpoolManifest {
    SpoolManifest(
      accountId: "a", clientCaptureId: "c", createdAtMs: 0, updatedAtMs: 0, stage: stage, captureId: nil, attempt: 1,
      protocolVersion: "capture-spec-v2", gateConfigHash: "h", device: [:], camera: [:], frames: [], verdict: nil,
      checkingSinceMs: nil, error: nil, attemptTelemetry: nil)
  }

  /// The phone asks to stay awake for a burst only while frames are still to be sent; from `checking` on the
  /// server works alone.
  func testUploadKeepsGoingOnlyWhileFramesAreOnThePhone() {
    for stage in [SpoolStage.pending_create, .uploading, .finalizing] {
      XCTAssertTrue(AppModel.stillSending(.waiting(manifest(stage), 1000, .offline)), stage.rawValue)
    }
    XCTAssertFalse(AppModel.stillSending(.waiting(manifest(.checking), 1000, .checking)))
    XCTAssertFalse(AppModel.stillSending(.terminal(manifest(.complete))))
    XCTAssertFalse(AppModel.stillSending(.idle))
    XCTAssertFalse(AppModel.stillSending(.blocked))
  }
}
