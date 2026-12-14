import Foundation

public struct CatalogMetadataMatch: Identifiable, Sendable, Equatable {
    public let recordingID: String
    public let releaseGroupID: String
    public let releaseID: String?
    public let artist: String
    public let title: String
    public let album: String
    public let trackNumber: Int?
    public let totalTracks: Int?
    public let year: Int?
    public let genre: String
    public let artwork: EmbeddedArtwork?
    public let confidence: Double

    public init(
        recordingID: String,
        releaseGroupID: String,
        releaseID: String? = nil,
        artist: String,
        title: String,
        album: String,
        trackNumber: Int?,
        totalTracks: Int?,
        year: Int?,
        genre: String,
        artwork: EmbeddedArtwork?,
        confidence: Double
    ) {
        self.recordingID = recordingID
        self.releaseGroupID = releaseGroupID
        self.releaseID = releaseID
        self.artist = artist
        self.title = title
        self.album = album
        self.trackNumber = trackNumber
        self.totalTracks = totalTracks
        self.year = year
        self.genre = genre
        self.artwork = artwork
        self.confidence = confidence
    }

    public var id: String { recordingID }
    public var recordingURL: URL? { URL(string: "https://musicbrainz.org/recording/\(recordingID)") }
    public var releaseGroupURL: URL? { URL(string: "https://musicbrainz.org/release-group/\(releaseGroupID)") }
    public var releaseURL: URL? {
        releaseID.flatMap { URL(string: "https://musicbrainz.org/release/\($0)") }
    }
}

public struct CatalogMetadataProposal: Identifiable, Sendable, Equatable {
    public let fileURL: URL
    public let match: CatalogMetadataMatch

    public init(fileURL: URL, match: CatalogMetadataMatch) {
        self.fileURL = fileURL.standardizedFileURL
        self.match = match
    }

    public var id: URL { fileURL }
}

public struct CatalogMetadataApplicationOptions: Sendable, Equatable {
    public var includeAlbum: Bool
    public var includeTrack: Bool
    public var includeYear: Bool
    public var includeGenre: Bool
    public var includeArtwork: Bool
    public var onlyFillMissing: Bool
    public var replaceExistingArtwork: Bool

    public init(
        includeAlbum: Bool = true,
        includeTrack: Bool = true,
        includeYear: Bool = true,
        includeGenre: Bool = true,
        includeArtwork: Bool = true,
        onlyFillMissing: Bool = true,
        replaceExistingArtwork: Bool = false
    ) {
        self.includeAlbum = includeAlbum
        self.includeTrack = includeTrack
        self.includeYear = includeYear
        self.includeGenre = includeGenre
        self.includeArtwork = includeArtwork
        self.onlyFillMissing = onlyFillMissing
        self.replaceExistingArtwork = replaceExistingArtwork
    }
}

public struct PlannedCatalogMetadataUpdate: Identifiable, Sendable, Equatable {
    public let fileURL: URL
    public let values: [MetadataField: String]
    public let artwork: EmbeddedArtwork?

    public var id: URL { fileURL }
}

public enum CatalogMetadataApplicationPlanner {
    public static func plan(
        files: [AudioFile],
        proposals: [CatalogMetadataProposal],
        options: CatalogMetadataApplicationOptions
    ) -> [PlannedCatalogMetadataUpdate] {
        let filesByID = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        return proposals.compactMap { proposal in
            guard let file = filesByID[proposal.id] else { return nil }
            var values: [MetadataField: String] = [:]

            func mayWrite(_ field: MetadataField) -> Bool {
                !options.onlyFillMissing || file.metadata.value(for: field).isEmpty
            }

            if options.includeAlbum, !proposal.match.album.isEmpty, mayWrite(.album) {
                values[.album] = proposal.match.album
            }
            if options.includeTrack {
                if let track = proposal.match.trackNumber, mayWrite(.trackNumber) {
                    values[.trackNumber] = String(track)
                }
                if let total = proposal.match.totalTracks, mayWrite(.totalTracks) {
                    values[.totalTracks] = String(total)
                }
            }
            if options.includeYear, let year = proposal.match.year, mayWrite(.year) {
                values[.year] = String(year)
            }
            if options.includeGenre, !proposal.match.genre.isEmpty, mayWrite(.genre) {
                values[.genre] = proposal.match.genre
            }
            let artwork = options.includeArtwork
                && (file.metadata.primaryArtwork == nil || options.replaceExistingArtwork)
                ? proposal.match.artwork
                : nil

            guard !values.isEmpty || artwork != nil else { return nil }
            return PlannedCatalogMetadataUpdate(fileURL: proposal.fileURL, values: values, artwork: artwork)
        }
    }
}

public enum MetadataLookupError: LocalizedError, Sendable, Equatable {
    case missingArtistOrTitle
    case invalidReleaseReference
    case trackNotFound
    case noConfidentMatch
    case invalidResponse
    case serviceUnavailable(Int)
    case invalidJSON
    case invalidData

    public var errorDescription: String? {
        switch self {
        case .missingArtistOrTitle: "Artist and Title are required for lookup."
        case .invalidReleaseReference: "Enter a MusicBrainz release URL or a 36-character release ID."
        case .trackNotFound: "That release does not contain a track matching this file's title."
        case .noConfidentMatch: "No catalog match was found. Use Override to pick a MusicBrainz release manually."
        case .invalidResponse: "The metadata service returned an invalid response."
        case .serviceUnavailable(503): "The metadata service is temporarily unavailable (HTTP 503). Try again shortly."
        case .serviceUnavailable(let status): "The metadata service returned HTTP \(status)."
        case .invalidJSON: "The metadata service returned a response that wasn’t valid JSON."
        case .invalidData: "The metadata service returned unreadable data."
        }
    }
}

public actor MusicBrainzRateLimiter {
    public static let shared = MusicBrainzRateLimiter()
    private let minimumInterval: TimeInterval
    private var lastRequestDate: Date?

    public init(minimumInterval: TimeInterval = 1.05) {
        self.minimumInterval = max(0, minimumInterval)
    }

    public func waitForPermission() async throws {
        if let lastRequestDate {
            let remaining = minimumInterval - Date().timeIntervalSince(lastRequestDate)
            if remaining > 0 {
                try await Task.sleep(for: .milliseconds(Int((remaining * 1_000).rounded(.up))))
            }
        }
        try Task.checkCancellation()
        lastRequestDate = Date()
    }
}

public typealias MetadataLookupDataLoader = @Sendable (URLRequest) async throws -> (Data, URLResponse)

public struct MetadataLookupService: Sendable {
    private let rateLimiter: MusicBrainzRateLimiter
    private let loadData: MetadataLookupDataLoader
    private let userAgent: String
    private let automaticConfidenceThreshold = 0.68
    private let reviewConfidenceThreshold = 0.42

    public init() {
        self.init(rateLimiter: .shared) { request in
            try await URLSession.shared.data(for: request)
        }
    }

    public init(
        rateLimiter: MusicBrainzRateLimiter,
        userAgent: String = "TagMason/1.3.0 (https://github.com/bytePatrol/TagMason)",
        loadData: @escaping MetadataLookupDataLoader
    ) {
        self.rateLimiter = rateLimiter
        self.userAgent = userAgent
        self.loadData = loadData
    }

    public func lookup(artist: String, title: String, duration: TimeInterval? = nil) async throws -> CatalogMetadataMatch {
        let artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !artist.isEmpty, !title.isEmpty else { throw MetadataLookupError.missingArtistOrTitle }

        let strictResponse: RecordingSearchResponse = try await requestMusicBrainz(
            path: "/ws/2/recording",
            queryItems: [
                URLQueryItem(name: "query", value: "recording:\"\(luceneEscaped(title))\" AND artist:\"\(luceneEscaped(artist))\""),
                URLQueryItem(name: "fmt", value: "json"),
                URLQueryItem(name: "limit", value: "10")
            ]
        )

        let strictCandidate = selectBest(from: strictResponse.recordings, artist: artist, title: title, duration: duration)
        if let strictCandidate, strictCandidate.confidence >= automaticConfidenceThreshold {
            return await metadataMatch(from: strictCandidate)
        }

        let broadResponse: RecordingSearchResponse = try await requestMusicBrainz(
            path: "/ws/2/recording",
            queryItems: [
                URLQueryItem(name: "query", value: "\(luceneEscaped(title)) \(luceneEscaped(artist))"),
                URLQueryItem(name: "fmt", value: "json"),
                URLQueryItem(name: "limit", value: "25")
            ]
        )

        let broadCandidate = selectBest(from: broadResponse.recordings, artist: artist, title: title, duration: duration)
        let selected = [strictCandidate, broadCandidate].compactMap(\.self).max { $0.confidence < $1.confidence }
        guard let selected, selected.confidence >= reviewConfidenceThreshold else {
            throw MetadataLookupError.noConfidentMatch
        }

        return await metadataMatch(from: selected)
    }

    private func metadataMatch(from selected: SelectedCandidate) async -> CatalogMetadataMatch {
        async let genre = fetchGenre(releaseGroupID: selected.releaseGroup.id)
        async let artwork = fetchArtwork(releaseGroupID: selected.releaseGroup.id)
        let (resolvedGenre, resolvedArtwork) = await (genre, artwork)

        return CatalogMetadataMatch(
            recordingID: selected.recording.id,
            releaseGroupID: selected.releaseGroup.id,
            releaseID: selected.release.id,
            artist: selected.recording.artistDisplay,
            title: selected.recording.title,
            album: selected.releaseGroup.title.isEmpty ? selected.release.title : selected.releaseGroup.title,
            trackNumber: selected.trackNumber,
            totalTracks: selected.totalTracks,
            year: year(from: selected.recording.firstReleaseDate) ?? year(from: selected.release.date),
            genre: resolvedGenre,
            artwork: resolvedArtwork,
            confidence: selected.confidence
        )
    }

    /// Resolves a user-supplied MusicBrainz release URL or MBID and selects the
    /// track within that exact release that best matches the file being edited.
    public func lookup(
        releaseReference: String,
        artist: String,
        title: String,
        duration: TimeInterval? = nil
    ) async throws -> CatalogMetadataMatch {
        let artist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw MetadataLookupError.missingArtistOrTitle }
        guard let releaseID = Self.musicBrainzReleaseID(from: releaseReference) else {
            throw MetadataLookupError.invalidReleaseReference
        }

        let release: Release = try await requestMusicBrainz(
            path: "/ws/2/release/\(releaseID)",
            queryItems: [
                URLQueryItem(name: "fmt", value: "json"),
                URLQueryItem(name: "inc", value: "recordings+release-groups+artist-credits")
            ]
        )
        guard let releaseGroup = release.releaseGroup else { throw MetadataLookupError.invalidData }
        guard let selected = selectTrack(in: release, requestedArtist: artist, requestedTitle: title, duration: duration),
              selected.score >= 0.52 else {
            throw MetadataLookupError.trackNotFound
        }

        async let genre = fetchGenre(releaseGroupID: releaseGroup.id)
        async let artwork = fetchArtwork(releaseID: release.id, releaseGroupID: releaseGroup.id)
        let (resolvedGenre, resolvedArtwork) = await (genre, artwork)
        let recordingArtist = selected.track.recording?.artistDisplay ?? ""
        let resolvedArtist = recordingArtist.nonempty ?? release.artistDisplay.nonempty ?? artist

        return CatalogMetadataMatch(
            recordingID: selected.track.recording?.id ?? release.id,
            releaseGroupID: releaseGroup.id,
            releaseID: release.id,
            artist: resolvedArtist,
            title: selected.track.recording?.title.nonempty ?? selected.track.title,
            album: release.title,
            trackNumber: integerPrefix(selected.track.number) ?? selected.position,
            totalTracks: selected.medium.trackCount ?? release.trackCount,
            year: year(from: release.date) ?? year(from: releaseGroup.firstReleaseDate),
            genre: resolvedGenre,
            artwork: resolvedArtwork,
            confidence: selected.score
        )
    }

    public static func musicBrainzReleaseID(from reference: String) -> String? {
        let reference = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        if let uuid = UUID(uuidString: reference) { return uuid.uuidString.lowercased() }
        guard let components = URLComponents(string: reference),
              components.scheme?.lowercased() == "https",
              ["musicbrainz.org", "www.musicbrainz.org"].contains(components.host?.lowercased() ?? "") else {
            return nil
        }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count == 2, parts[0].lowercased() == "release",
              let uuid = UUID(uuidString: parts[1]) else { return nil }
        return uuid.uuidString.lowercased()
    }

    private func fetchGenre(releaseGroupID: String) async -> String {
        do {
            let response: ReleaseGroupGenreResponse = try await requestMusicBrainz(
                path: "/ws/2/release-group/\(releaseGroupID)",
                queryItems: [
                    URLQueryItem(name: "fmt", value: "json"),
                    URLQueryItem(name: "inc", value: "genres")
                ]
            )
            guard let genre = response.genres.max(by: { $0.count < $1.count })?.name else { return "" }
            return displayGenre(genre)
        } catch {
            return ""
        }
    }

    private func fetchArtwork(releaseGroupID: String) async -> EmbeddedArtwork? {
        await fetchArtwork(path: "release-group/\(releaseGroupID)")
    }

    private func fetchArtwork(releaseID: String, releaseGroupID: String) async -> EmbeddedArtwork? {
        if let artwork = await fetchArtwork(path: "release/\(releaseID)") { return artwork }
        return await fetchArtwork(releaseGroupID: releaseGroupID)
    }

    private func fetchArtwork(path: String) async -> EmbeddedArtwork? {
        guard let url = URL(string: "https://coverartarchive.org/\(path)/front-1200") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("image/jpeg,image/png;q=0.9", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await loadData(request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return try EmbeddedArtwork.imported(from: data)
        } catch {
            return nil
        }
    }

    private func requestMusicBrainz<Response: Decodable>(
        path: String,
        queryItems: [URLQueryItem]
    ) async throws -> Response {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "musicbrainz.org"
        components.path = path
        components.queryItems = queryItems
        guard let url = components.url else { throw MetadataLookupError.invalidResponse }

        for attempt in 0..<3 {
            try await rateLimiter.waitForPermission()
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await loadData(request)
            guard let http = response as? HTTPURLResponse else { throw MetadataLookupError.invalidResponse }
            if http.statusCode == 200 {
                do {
                    return try JSONDecoder().decode(Response.self, from: data)
                } catch DecodingError.dataCorrupted(let context) where context.codingPath.isEmpty {
                    throw MetadataLookupError.invalidJSON
                } catch {
                    throw MetadataLookupError.invalidData
                }
            }

            let transientStatuses = [429, 502, 503, 504]
            guard transientStatuses.contains(http.statusCode), attempt < 2 else {
                throw MetadataLookupError.serviceUnavailable(http.statusCode)
            }
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            let backoff = retryAfter ?? pow(2, Double(attempt))
            try await Task.sleep(for: .milliseconds(Int((min(10, max(0.25, backoff)) * 1_000).rounded(.up))))
        }
        throw MetadataLookupError.invalidResponse
    }

    private func selectBest(
        from recordings: [Recording],
        artist: String,
        title: String,
        duration: TimeInterval?
    ) -> SelectedCandidate? {
        recordings.compactMap { recording -> SelectedCandidate? in
            guard let releaseChoice = bestRelease(for: recording, requestedTitle: title) else { return nil }
            let titleSimilarity = similarity(recording.title, title)
            let artistSimilarity = similarity(recording.artistDisplay, artist)
            let apiScore = min(1, max(0, Double(recording.score) / 100))
            let durationScore: Double
            if let expected = duration, expected > 0, let milliseconds = recording.length {
                let difference = abs(Double(milliseconds) / 1_000 - expected)
                durationScore = max(0, 1 - difference / 30)
            } else {
                durationScore = 0.65
            }
            var confidence = apiScore * 0.30 + titleSimilarity * 0.32 + artistSimilarity * 0.28 + durationScore * 0.10
            let qualifier = normalize("\(recording.title) \(recording.disambiguation ?? "")")
            let requested = normalize(title)
            for word in ["live", "remix", "karaoke", "instrumental", "acoustic"]
                where qualifier.contains(word) && !requested.contains(word) {
                confidence -= 0.12
            }
            confidence += releaseChoice.preference / 1_000
            return SelectedCandidate(
                recording: recording,
                release: releaseChoice.release,
                releaseGroup: releaseChoice.releaseGroup,
                trackNumber: releaseChoice.trackNumber,
                totalTracks: releaseChoice.totalTracks,
                confidence: min(1, max(0, confidence))
            )
        }.max { $0.confidence < $1.confidence }
    }

    private func selectTrack(
        in release: Release,
        requestedArtist: String,
        requestedTitle: String,
        duration: TimeInterval?
    ) -> SelectedTrack? {
        release.media.enumerated().flatMap { mediumIndex, medium in
            medium.tracks.enumerated().map { trackIndex, track in
                let trackArtist = track.recording?.artistDisplay.nonempty ?? release.artistDisplay
                let titleScore = max(similarity(track.title, requestedTitle), similarity(track.recording?.title ?? "", requestedTitle))
                let artistScore = requestedArtist.isEmpty ? 0.8 : similarity(trackArtist, requestedArtist)
                let durationScore: Double
                if let expected = duration, expected > 0,
                   let milliseconds = track.length ?? track.recording?.length {
                    durationScore = max(0, 1 - abs(Double(milliseconds) / 1_000 - expected) / 45)
                } else {
                    durationScore = 0.7
                }
                let score = titleScore * 0.70 + artistScore * 0.20 + durationScore * 0.10
                return SelectedTrack(
                    track: track,
                    medium: medium,
                    position: track.position ?? medium.trackOffset.map { $0 + trackIndex + 1 } ?? trackIndex + 1,
                    mediumIndex: mediumIndex,
                    score: score
                )
            }
        }.max {
            if $0.score == $1.score { return $0.mediumIndex > $1.mediumIndex }
            return $0.score < $1.score
        }
    }

    private func bestRelease(for recording: Recording, requestedTitle: String) -> ReleaseChoice? {
        recording.releases?.compactMap { release -> ReleaseChoice? in
            guard let group = release.releaseGroup else { return nil }
            var preference = 0.0
            if release.status?.caseInsensitiveCompare("Official") == .orderedSame { preference += 18 }
            if release.status?.caseInsensitiveCompare("Bootleg") == .orderedSame { preference -= 30 }
            switch group.primaryType?.lowercased() {
            case "album": preference += 14
            case "single": preference += 10
            case "ep": preference += 8
            default: break
            }
            if group.secondaryTypes.contains(where: { $0.caseInsensitiveCompare("Compilation") == .orderedSame }) {
                preference -= 8
            }
            if release.date != nil { preference += 2 }

            var chosenTrack: Track?
            var chosenMedium: Medium?
            for medium in release.media {
                if let exact = medium.tracks.first(where: { similarity($0.title, requestedTitle) >= 0.95 }) {
                    chosenTrack = exact
                    chosenMedium = medium
                    preference += 8
                    break
                }
            }
            return ReleaseChoice(
                release: release,
                releaseGroup: group,
                trackNumber: chosenTrack.flatMap { integerPrefix($0.number) }
                    ?? chosenMedium.flatMap { medium in medium.trackOffset.map { $0 + 1 } },
                totalTracks: chosenMedium?.trackCount ?? release.trackCount,
                preference: preference
            )
        }.max { $0.preference < $1.preference }
    }

    private func similarity(_ lhs: String, _ rhs: String) -> Double {
        let lhs = normalize(lhs)
        let rhs = normalize(rhs)
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        if lhs == rhs { return 1 }
        if lhs.contains(rhs) || rhs.contains(lhs) { return 0.82 }
        let left = Set(lhs.split(separator: " ").map(String.init))
        let right = Set(rhs.split(separator: " ").map(String.init))
        return Double(left.intersection(right).count) / Double(max(1, left.union(right).count))
    }

    private func normalize(_ value: String) -> String {
        var value = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
        value = value.replacingOccurrences(of: "&", with: " and ")
        value = value.replacingOccurrences(of: #"\b(featuring|feat|ft)\.?\b"#, with: " feat ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
        return value.split(separator: " ").joined(separator: " ")
    }

    private func luceneEscaped(_ value: String) -> String {
        let special = CharacterSet(charactersIn: #"+\-!(){}[]^"~*?:\\/"#)
        return value.unicodeScalars.map { special.contains($0) ? "\\\(Character($0))" : String(Character($0)) }.joined()
    }

    private func integerPrefix(_ value: String?) -> Int? {
        guard let value,
              let match = value.range(of: #"\d+"#, options: .regularExpression) else { return nil }
        return Int(value[match])
    }

    private func year(from date: String?) -> Int? {
        guard let date, date.count >= 4 else { return nil }
        return Int(date.prefix(4))
    }

    private func displayGenre(_ genre: String) -> String {
        genre.capitalized
            .replacingOccurrences(of: "R&b", with: "R&B")
            .replacingOccurrences(of: "Rnb", with: "R&B")
            .replacingOccurrences(of: "Edm", with: "EDM")
    }
}

private struct SelectedCandidate {
    let recording: Recording
    let release: Release
    let releaseGroup: ReleaseGroup
    let trackNumber: Int?
    let totalTracks: Int?
    let confidence: Double
}

private struct ReleaseChoice {
    let release: Release
    let releaseGroup: ReleaseGroup
    let trackNumber: Int?
    let totalTracks: Int?
    let preference: Double
}

private struct SelectedTrack {
    let track: Track
    let medium: Medium
    let position: Int
    let mediumIndex: Int
    let score: Double
}

private struct RecordingSearchResponse: Decodable {
    let recordings: [Recording]
}

private struct Recording: Decodable {
    let id: String
    let score: Int
    let title: String
    let length: Int?
    let disambiguation: String?
    let firstReleaseDate: String?
    let artistCredit: [ArtistCredit]
    let releases: [Release]?

    var artistDisplay: String {
        artistCredit.map { $0.name + ($0.joinPhrase ?? "") }.joined()
    }

    enum CodingKeys: String, CodingKey {
        case id, score, title, length, disambiguation, releases
        case firstReleaseDate = "first-release-date"
        case artistCredit = "artist-credit"
    }
}

private struct ArtistCredit: Decodable {
    let name: String
    let joinPhrase: String?

    enum CodingKeys: String, CodingKey {
        case name
        case joinPhrase = "joinphrase"
    }
}

private struct Release: Decodable {
    let id: String
    let title: String
    let status: String?
    let date: String?
    let trackCount: Int?
    let media: [Medium]
    let releaseGroup: ReleaseGroup?
    let artistCredit: [ArtistCredit]

    var artistDisplay: String {
        artistCredit.map { $0.name + ($0.joinPhrase ?? "") }.joined()
    }

    enum CodingKeys: String, CodingKey {
        case id, title, status, date, media
        case trackCount = "track-count"
        case releaseGroup = "release-group"
        case artistCredit = "artist-credit"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        status = try values.decodeIfPresent(String.self, forKey: .status)
        date = try values.decodeIfPresent(String.self, forKey: .date)
        trackCount = try values.decodeIfPresent(Int.self, forKey: .trackCount)
        media = try values.decodeIfPresent([Medium].self, forKey: .media) ?? []
        releaseGroup = try values.decodeIfPresent(ReleaseGroup.self, forKey: .releaseGroup)
        artistCredit = try values.decodeIfPresent([ArtistCredit].self, forKey: .artistCredit) ?? []
    }
}

private struct ReleaseGroup: Decodable {
    let id: String
    let title: String
    let primaryType: String?
    let secondaryTypes: [String]
    let firstReleaseDate: String?

    enum CodingKeys: String, CodingKey {
        case id, title
        case primaryType = "primary-type"
        case secondaryTypes = "secondary-types"
        case firstReleaseDate = "first-release-date"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        primaryType = try values.decodeIfPresent(String.self, forKey: .primaryType)
        secondaryTypes = try values.decodeIfPresent([String].self, forKey: .secondaryTypes) ?? []
        firstReleaseDate = try values.decodeIfPresent(String.self, forKey: .firstReleaseDate)
    }
}

private struct Medium: Decodable {
    let trackCount: Int?
    let trackOffset: Int?
    let tracks: [Track]

    enum CodingKeys: String, CodingKey {
        case tracks
        case track
        case trackCount = "track-count"
        case trackOffset = "track-offset"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        trackCount = try values.decodeIfPresent(Int.self, forKey: .trackCount)
        trackOffset = try values.decodeIfPresent(Int.self, forKey: .trackOffset)
        tracks = try values.decodeIfPresent([Track].self, forKey: .track)
            ?? values.decodeIfPresent([Track].self, forKey: .tracks)
            ?? []
    }
}

private struct Track: Decodable {
    let number: String?
    let position: Int?
    let title: String
    let length: Int?
    let recording: TrackRecording?
}

private struct TrackRecording: Decodable {
    let id: String
    let title: String
    let length: Int?
    let artistCredit: [ArtistCredit]

    var artistDisplay: String {
        artistCredit.map { $0.name + ($0.joinPhrase ?? "") }.joined()
    }

    enum CodingKeys: String, CodingKey {
        case id, title, length
        case artistCredit = "artist-credit"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
        length = try values.decodeIfPresent(Int.self, forKey: .length)
        artistCredit = try values.decodeIfPresent([ArtistCredit].self, forKey: .artistCredit) ?? []
    }
}

private struct ReleaseGroupGenreResponse: Decodable {
    let genres: [GenreCount]

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        genres = try values.decodeIfPresent([GenreCount].self, forKey: .genres) ?? []
    }

    private enum CodingKeys: String, CodingKey { case genres }
}

private struct GenreCount: Decodable {
    let name: String
    let count: Int
}

private extension String {
    var nonempty: String? { isEmpty ? nil : self }
}
