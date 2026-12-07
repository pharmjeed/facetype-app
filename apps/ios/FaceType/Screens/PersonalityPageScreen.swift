//
//  PersonalityPageScreen.swift
//  ADR-022 (owner 2026-12-07): the written profile of the personality code the owner gave this person and chose
//  to show him: the compass, the full profile and the questions, as one self-contained page the server sends to
//  that person only (`GET /client/me/personality/page`). The page makes no outside request; the web view follows
//  nothing but its own load, and keeps nothing on the phone.
//

import SwiftUI
import WebKit

struct PersonalityPageScreen: View {
  @EnvironmentObject private var model: AppModel
  let code: String

  @State private var html: String?
  @State private var failed = false

  var body: some View {
    Group {
      if let html {
        HTMLPage(html: html).ignoresSafeArea(edges: .bottom)
      } else if failed {
        VStack(spacing: 14) {
          Text(s("profile.assigned_failed")).multilineTextAlignment(.center)
          Button(s("common.retry")) { Task { await load() } }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("personality.retry")
        }
        .padding()
      } else {
        ProgressView()
      }
    }
    .navigationTitle(code)
    .navigationBarTitleDisplayMode(.inline)
    .task { if html == nil { await load() } }
  }

  private func load() async {
    failed = false
    do {
      html = try await model.personalityPage()
    } catch {
      failed = true
    }
  }
}

/// A web view for one self-contained HTML string.
struct HTMLPage: UIViewRepresentable {
  let html: String

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let view = WKWebView(frame: .zero, configuration: configuration)
    view.navigationDelegate = context.coordinator
    view.accessibilityIdentifier = "personality.page"
    context.coordinator.shown = html
    view.loadHTMLString(html, baseURL: nil)
    return view
  }

  func updateUIView(_ view: WKWebView, context: Context) {
    guard context.coordinator.shown != html else { return }
    context.coordinator.shown = html
    view.loadHTMLString(html, baseURL: nil)
  }

  final class Coordinator: NSObject, WKNavigationDelegate {
    var shown: String?

    func webView(
      _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      // Only the page's own load; a tapped link goes nowhere.
      decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
    }
  }
}
