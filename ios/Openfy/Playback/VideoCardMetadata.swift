import Foundation

struct VideoCardMetadata {
    let subtitle: String
    let duration: String?

    init(_ song: YouTubeSong, artistShelf: Bool) {
        let artists = song.artists.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: ", ")
        let views = song.views?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        subtitle = artistShelf && !views.isEmpty ? views
            : [artists, views].filter { !$0.isEmpty }.joined(separator: " · ")
        duration = song.duration.flatMap { seconds in
            guard seconds >= 1, seconds < Double(Int.max) else { return nil }
            return Theme.TimeFormat.mmss(seconds)
        }
    }
}
