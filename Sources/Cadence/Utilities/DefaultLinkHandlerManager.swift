import AppKit

/// Resolving a handler is read-only. Only the four explicit Settings actions change defaults.
@MainActor
struct DefaultLinkHandlerManager {
    enum Group: CaseIterable, Hashable {
        case music, podcasts

        var schemes: [String] {
            self == .music ? ["music", "musics", "itms", "itmss"] : ["podcasts", "podcast", "feed"]
        }
        var systemApp: URL {
            URL(fileURLWithPath: self == .music ? "/System/Applications/Music.app" : "/System/Applications/Podcasts.app")
        }
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func handler(for scheme: String) -> URL? {
        // Every scheme comes from Group.schemes, never from a pasted URL.
        guard let probe = URL(string: "\(scheme)://example.invalid/") else { return nil }
        return NSWorkspace.shared.urlForApplication(toOpen: probe)
    }

    private func isCadence(_ scheme: String) -> Bool {
        guard let ownID = Bundle.main.bundleIdentifier,
              let url = handler(for: scheme) else { return false }
        return Bundle(url: url)?.bundleIdentifier == ownID
    }

    var isCadenceDefaultForAppleMusic: Bool { isCadence("music") }
    var isCadenceDefaultForPodcasts: Bool { isCadence("podcasts") }

    func status(for group: Group) -> String {
        let names = group.schemes.map { scheme in
            handler(for: scheme)?.deletingPathExtension().lastPathComponent ?? L("Не назначено", "Unassigned")
        }
        if Set(names).count == 1 {
            return names[0] + " · " + group.schemes.map { $0 + "://" }.joined(separator: ", ")
        }
        return zip(group.schemes, names).map { "\($0): \($1)" }.joined(separator: " · ")
    }

    private func packagedCadence() throws -> URL {
        let bundle = Bundle.main
        guard bundle.bundleURL.pathExtension.lowercased() == "app", bundle.bundleIdentifier != nil else {
            throw Failure(message: L("Запустите Cadence.app из папки «Программы». Исполняемый файл SwiftPM нельзя назначить обработчиком ссылок.",
                                     "Run Cadence.app from Applications. A bare SwiftPM executable cannot be registered as a link handler."))
        }
        return bundle.bundleURL
    }

    private func assign(_ group: Group, to app: URL) async throws {
        for scheme in group.schemes {
            if handler(for: scheme)?.standardizedFileURL == app.standardizedFileURL { continue }
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme)
            } catch {
                throw Failure(message: L("Не удалось назначить \(scheme)://. Проверьте текущие назначения: ",
                                         "Could not assign \(scheme)://. Check the current handlers: ") + error.localizedDescription)
            }
        }
    }

    func setCadenceAsAppleMusicHandler() async throws { try await assign(.music, to: packagedCadence()) }
    func restoreSystemAppleMusicHandler() async throws { try await assign(.music, to: Group.music.systemApp) }
    func setCadenceAsPodcastsHandler() async throws { try await assign(.podcasts, to: packagedCadence()) }
    func restoreSystemPodcastsHandler() async throws { try await assign(.podcasts, to: Group.podcasts.systemApp) }

    /// Never re-dispatch to the default handler (possibly Cadence), even if Podcasts fails.
    static func openInPodcasts(_ url: URL, completion: @escaping (Error?) -> Void) {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), ["https", "http", "podcast", "podcasts", "itms", "itmss"].contains(scheme),
              let host = parts.host?.lowercased(), ["podcasts.apple.com", "itunes.apple.com"].contains(host),
              parts.port == nil, parts.user == nil, parts.password == nil else {
            completion(Failure(message: L("Это не ссылка Apple Podcasts.", "This is not an Apple Podcasts link.")))
            return
        }
        let path = parts.path.split(separator: "/")
        let resource = path.first?.count == 2 ? path.dropFirst().first : path.first
        guard ["podcast", "episode", "search"].contains(resource.map(String.init) ?? "") else {
            completion(Failure(message: L("Эта страница не является выпуском или разделом Apple Podcasts.",
                                          "This page is not an Apple Podcasts episode or directory.")))
            return
        }
        // Use the system app's native scheme, rather than handing HTTPS to a browser.
        parts.scheme = "podcasts"
        parts.host = "podcasts.apple.com"
        guard let target = parts.url else {
            completion(Failure(message: L("Не удалось прочитать ссылку.", "Could not read the link.")))
            return
        }
        NSWorkspace.shared.open([target], withApplicationAt: Group.podcasts.systemApp,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            Task { @MainActor in completion(error) }
        }
    }
}
