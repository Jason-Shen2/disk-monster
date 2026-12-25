import AppKit
import Foundation
import SwiftUI

struct AppReleaseInfo: Equatable {
    let version: String
    let downloadURL: URL?
}

enum AppUpdateState: Equatable {
    case idle
    case checking
    case upToDate(current: String)
    case available(AppReleaseInfo)
    case unconfigured
    case failed(String)
}

@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    @Published private(set) var state: AppUpdateState = .idle

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0"
    }

    private static var configuredFeedURL: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "DMAppcastURL") as? String,
            let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
            url.scheme == "https", url.host != nil
        else { return nil }
        return url
    }

    func check(feedURL: URL? = nil) async {
        guard let url = feedURL ?? Self.configuredFeedURL else {
            state = .unconfigured
            return
        }
        state = .checking
        do {
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 12))
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https" else {
                state = .failed("HTTP error")
                return
            }
            if let release = Self.parse(data: data),
                release.version.compare(currentVersion, options: .numeric) == .orderedDescending
            {
                state = .available(release)
            } else {
                state = .upToDate(current: currentVersion)
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Supports both JSON release manifests (`{"version":"2.1.0","url":"https://..."}`)
    /// and Sparkle XML appcast (`sparkle:shortVersionString`).
    nonisolated static func parse(data: Data) -> AppReleaseInfo? {
        struct JSONManifest: Decodable {
            let version: String
            let url: String?
        }
        if let manifest = try? JSONDecoder().decode(JSONManifest.self, from: data), !manifest.version.isEmpty {
            return AppReleaseInfo(version: manifest.version, downloadURL: manifest.url.flatMap(URL.init(string:)))
        }
        let xml = String(decoding: data, as: UTF8.self)
        let versionPattern = #/sparkle:shortVersionString(?:="|>)([0-9][\w.\-+]*)/#
        guard
            let newest = xml.matches(of: versionPattern).map({ String($0.1) }).max(by: {
                $0.compare($1, options: .numeric) == .orderedAscending
            })
        else { return nil }
        let urlPattern = #/url="(https://[^"]+)"/#
        let link = xml.firstMatch(of: urlPattern).flatMap { URL(string: String($0.1)) }
        return AppReleaseInfo(version: newest, downloadURL: link)
    }
}
