import Foundation

enum RU {
    static func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let value = abs(count) % 100
        if (11...14).contains(value) { return many }
        switch value % 10 {
        case 1: return one
        case 2...4: return few
        default: return many
        }
    }

    static func tracks(_ count: Int) -> String {
        if AppLanguage.current.isRussian {
            return "\(count) \(plural(count, "трек", "трека", "треков"))"
        }
        return "\(count) \(count == 1 ? "track" : "tracks")"
    }

    static func albums(_ count: Int) -> String {
        if AppLanguage.current.isRussian {
            return "\(count) \(plural(count, "альбом", "альбома", "альбомов"))"
        }
        return "\(count) \(count == 1 ? "album" : "albums")"
    }

    static func artists(_ count: Int) -> String {
        if AppLanguage.current.isRussian {
            return "\(count) \(plural(count, "исполнитель", "исполнителя", "исполнителей"))"
        }
        return "\(count) \(count == 1 ? "artist" : "artists")"
    }

    static func playlists(_ count: Int) -> String {
        if AppLanguage.current.isRussian {
            return "\(count) \(plural(count, "плейлист", "плейлиста", "плейлистов"))"
        }
        return "\(count) \(count == 1 ? "playlist" : "playlists")"
    }
}
