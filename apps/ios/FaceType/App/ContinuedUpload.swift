//
//  ContinuedUpload.swift
//  ADR-037: the upload goes on after the person leaves the app. On iOS 26 and later a capture just taken starts a
//  continued processing task: iOS keeps the app running while frames are left to send and shows their progress,
//  where the person can stop it. Older systems keep the short background time of `UploadAssertion`.
//
//  The task only keeps the app running; the spool sends exactly as before. The frames are unreadable while the phone
//  is locked (complete data protection, unchanged), so a locked phone still waits until it is unlocked.
//

import BackgroundTasks
import Foundation

/// How far the frames on the phone have got, over however many captures join while the task runs.
struct UploadProgress: Equatable {
  private(set) var total: Int64 = 0
  private(set) var left: Int64 = 0
  var done: Int64 { total - left }

  /// More left than before means another capture joined: the total grows, what is done stays done.
  mutating func observe(left next: Int) {
    let next = Int64(max(0, next))
    if next > left { total += next - left }
    left = next
  }
}

@MainActor
final class ContinuedUpload {
  /// Listed in Info.plist under BGTaskSchedulerPermittedIdentifiers.
  static let identifier = "ai.facetype.upload"

  /// What is left to send; nil while it cannot be read (the phone is locked).
  private let remaining: @Sendable () async -> Int?
  /// Whether iOS is keeping the app running for the upload, so the screen may say the person can leave.
  private let onChange: (Bool) -> Void
  private var registered = false
  private var task: BGTask? { didSet { if (task == nil) != (oldValue == nil) { onChange(task != nil) } } }
  private var watch: Task<Void, Never>?

  init(remaining: @escaping @Sendable () async -> Int?, onChange: @escaping (Bool) -> Void) {
    self.remaining = remaining
    self.onChange = onChange
  }

  /// Called for a capture the person has just taken, with the app on screen: iOS accepts the request only then.
  /// A refusal changes nothing: the upload runs as on older systems.
  func begin(title: String, subtitle: String) {
    guard #available(iOS 26.0, *), task == nil else { return }
    if !registered {
      // Once per process: registering an identifier twice is an error.
      registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) {
        [weak self] launched in
        MainActor.assumeIsolated {
          guard let self, self.task == nil, let t = launched as? BGContinuedProcessingTask else {
            launched.setTaskCompleted(success: false)
            return
          }
          self.run(t)
        }
      }
      guard registered else { return }
    }
    let request = BGContinuedProcessingTaskRequest(identifier: Self.identifier, title: title, subtitle: subtitle)
    request.strategy = .fail
    try? BGTaskScheduler.shared.submit(request)
  }

  @available(iOS 26.0, *)
  private func run(_ t: BGContinuedProcessingTask) {
    task = t
    t.expirationHandler = { [weak self] in
      Task { @MainActor in self?.end(success: false) }
    }
    watch = Task { [weak self] in
      var progress = UploadProgress()
      while !Task.isCancelled {
        guard let self else { return }
        if let left = await self.remaining() {
          guard !Task.isCancelled else { return }
          progress.observe(left: left)
          t.progress.totalUnitCount = max(1, progress.total)
          t.progress.completedUnitCount = progress.total == 0 ? 1 : progress.done
          if left == 0 { return self.end(success: true) }
        }
        try? await Task.sleep(nanoseconds: 1_000_000_000)
      }
    }
  }

  /// Everything was sent, iOS or the person stopped the task, or the session ended.
  func end(success: Bool) {
    watch?.cancel()
    watch = nil
    let ending = task
    task = nil
    if let ending {
      ending.setTaskCompleted(success: success)
    } else if registered {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier)
    }
  }
}
