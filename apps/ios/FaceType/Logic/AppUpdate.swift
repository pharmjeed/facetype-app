//
//  AppUpdate.swift
//  FaceType AI — the update notice (ADR-033, owner 2026-12-26: «تمام ابنيها»).
//
//  When the app opens it asks Apple's public lookup which version of this app the App Store carries. If that
//  version is newer than the one installed, the root view offers the store page. The request carries the app's
//  bundle identifier and the device's region code only: nothing about the person or the account. Any failure
//  (no network, the app not in that store, an answer in another shape) means no notice.
//

import Foundation

enum AppUpdate {
  struct Offer: Equatable, Identifiable {
    let version: String
    let url: URL
    var id: String { version }
  }

  /// "2.1.19" is newer than "2.1.9": the parts are compared as numbers, a missing part counts as zero. A version
  /// with anything but digits and dots is never newer, so a malformed answer cannot raise the notice.
  static func isNewer(_ store: String, than installed: String) -> Bool {
    guard let a = parts(store), let b = parts(installed) else { return false }
    for i in 0..<max(a.count, b.count) {
      let x = i < a.count ? a[i] : 0
      let y = i < b.count ? b[i] : 0
      if x != y { return x > y }
    }
    return false
  }

  private static func parts(_ version: String) -> [Int]? {
    let pieces = version.split(separator: ".", omittingEmptySubsequences: false)
    guard !pieces.isEmpty, pieces.count <= 4 else { return nil }
    var out: [Int] = []
    for piece in pieces {
      guard !piece.isEmpty, piece.count <= 6, piece.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(piece)
      else { return nil }
      out.append(n)
    }
    return out
  }

  /// The store's version and page out of the lookup answer; nil unless the page is an https App Store address.
  static func parse(lookup data: Data) -> Offer? {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
      let first = (root["results"] as? [[String: Any]])?.first,
      let version = first["version"] as? String, parts(version) != nil,
      let raw = first["trackViewUrl"] as? String, let url = URL(string: raw),
      url.scheme?.lowercased() == "https", url.host?.lowercased() == "apps.apple.com"
    else { return nil }
    return Offer(version: version, url: url)
  }

  static func lookupURL(bundleId: String, region: String?) -> URL? {
    var components = URLComponents(string: "https://itunes.apple.com/lookup")
    var items = [URLQueryItem(name: "bundleId", value: bundleId)]
    if let region, region.count == 2, region.allSatisfy({ $0.isASCII && $0.isLetter }) {
      items.append(URLQueryItem(name: "country", value: region.lowercased()))
    }
    components?.queryItems = items
    return components?.url
  }

  /// The offer to show, or nil. Tries the device's region first, then the lookup's default store.
  static func check(installed: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                    bundleId: String? = Bundle.main.bundleIdentifier) async -> Offer? {
    guard let installed, let bundleId else { return nil }
    let region: String?
    if #available(iOS 16.0, *) { region = Locale.current.region?.identifier } else { region = Locale.current.regionCode }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 8
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    let session = URLSession(configuration: config)
    for candidate in region == nil ? [nil] : [region, nil] {
      guard let url = lookupURL(bundleId: bundleId, region: candidate),
        let (data, response) = try? await session.data(from: url),
        (response as? HTTPURLResponse)?.statusCode == 200, let offer = parse(lookup: data)
      else { continue }
      return isNewer(offer.version, than: installed) ? offer : nil
    }
    return nil
  }
}
