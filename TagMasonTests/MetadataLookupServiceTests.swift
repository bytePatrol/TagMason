import Foundation
import Testing
@testable import TagMasonCore

struct MetadataLookupServiceTests {
    @Test("Lookup keeps usable MusicBrainz matches when a recording has no releases")
    func lookupWithUnreleasedRecording() async throws {
        // Excerpt from a MusicBrainz search response, with one usable result and one without releases.
        let fixture = try #require(Bundle(for: MusicBrainzFixtureBundleToken.self)
            .url(forResource: "musicbrainz-patient-zero", withExtension: "json"))
        let data = try Data(contentsOf: fixture)
        let service = MetadataLookupService(
            rateLimiter: MusicBrainzRateLimiter(minimumInterval: 0)
        ) { request in
            let url = try #require(request.url)
            if url.path == "/ws/2/recording" {
                #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [
                    URLQueryItem(name: "query", value: "recording:\"Patient Zero\" AND artist:\"Taylor Swift\""),
                    URLQueryItem(name: "fmt", value: "json"),
                    URLQueryItem(name: "limit", value: "10")
                ])
                #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
                #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("TagMason/") == true)
                return (data, Self.response(url: url, status: 200))
            }
            return (Data(), Self.response(url: url, status: 404))
        }

        let match = try await service.lookup(artist: "Taylor Swift", title: "Patient Zero", duration: 226)
        #expect(match.recordingID == "320a8f7b-9035-49f9-b32c-c92546d395b9")
        #expect(match.artist == "Taylor Swift")
        #expect(match.title == "Patient Zero")
        #expect(match.album == "Patient Zero")
    }

    @Test("Lookup reports invalid JSON separately from HTTP errors", arguments: [200, 403, 503])
    func lookupReportsResponseError(status: Int) async {
        let service = MetadataLookupService(
            rateLimiter: MusicBrainzRateLimiter(minimumInterval: 0)
        ) { request in
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "text/html", "Retry-After": "0"]
            ))
            return (Data("<html><body>Service error</body></html>".utf8), response)
        }
        let description = switch status {
        case 200: "The metadata service returned a response that wasn’t valid JSON."
        case 503: "The metadata service is temporarily unavailable (HTTP 503). Try again shortly."
        default: "The metadata service returned HTTP \(status)."
        }
        do {
            _ = try await service.lookup(artist: "Taylor Swift", title: "Patient Zero")
            Issue.record("Expected the lookup to fail")
        } catch {
            #expect(error.localizedDescription == description)
        }
    }

    @Test("Lookup chooses the canonical release and returns metadata, genre, and artwork")
    func lookupReturnsCompleteMatch() async throws {
        let recorder = LookupRequestRecorder()
        let service = MetadataLookupService(
            rateLimiter: MusicBrainzRateLimiter(minimumInterval: 0),
            userAgent: "TagMasonTests/1.0 (test@example.com)"
        ) { request in
            try await recorder.response(for: request)
        }

        let match = try await service.lookup(artist: "Akon", title: "Ghetto", duration: 244)

        #expect(match.recordingID == "recording-studio")
        #expect(match.releaseGroupID == "group-trouble")
        #expect(match.releaseID == "release-trouble")
        #expect(match.artist == "Akon")
        #expect(match.title == "Ghetto")
        #expect(match.album == "Trouble")
        #expect(match.trackNumber == 5)
        #expect(match.totalTracks == 15)
        #expect(match.year == 2004)
        #expect(match.genre == "Contemporary R&B")
        #expect(match.artwork?.format == .png)
        #expect(match.confidence >= 0.78)

        let requests = await recorder.requests
        #expect(requests.count == 3)
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "User-Agent")?.contains("TagMasonTests") == true })
        #expect(requests.contains { $0.url?.host == "coverartarchive.org" })
        let searchURL = try #require(requests.first { $0.url?.path == "/ws/2/recording" }?.url)
        let query = try #require(URLComponents(url: searchURL, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.contains(URLQueryItem(name: "query", value: "recording:\"Ghetto\" AND artist:\"Akon\"")))
    }

    @Test("A MusicBrainz release link overrides the automatic match with the exact edition")
    func exactReleaseOverrideReturnsTrackMetadata() async throws {
        let recorder = ManualReleaseRequestRecorder()
        let service = MetadataLookupService(
            rateLimiter: MusicBrainzRateLimiter(minimumInterval: 0),
            userAgent: "TagMasonTests/1.0 (test@example.com)"
        ) { request in
            try await recorder.response(for: request)
        }

        let match = try await service.lookup(
            releaseReference: "https://musicbrainz.org/release/24b599bb-f4d5-4e66-86b6-056ea453fb3c?from=test",
            artist: "Wilson Philips",
            title: "Hold On",
            duration: 267
        )

        #expect(match.recordingID == "7ea78451-85a3-47bc-a713-b24fb107f85a")
        #expect(match.releaseID == "24b599bb-f4d5-4e66-86b6-056ea453fb3c")
        #expect(match.releaseGroupID == "2c022a7c-8b15-3dc0-af9e-ce76f8f8ade5")
        #expect(match.artist == "Wilson Phillips")
        #expect(match.title == "Hold On")
        #expect(match.album == "Hold On")
        #expect(match.trackNumber == 1)
        #expect(match.totalTracks == 3)
        #expect(match.year == 1990)
        #expect(match.genre == "Pop")
        #expect(match.artwork?.format == .png)

        let requests = await recorder.requests
        #expect(requests.count == 3)
        #expect(requests.contains { $0.url?.path == "/ws/2/release/24b599bb-f4d5-4e66-86b6-056ea453fb3c" })
        #expect(requests.contains { $0.url?.path == "/release/24b599bb-f4d5-4e66-86b6-056ea453fb3c/front-1200" })
    }

    @Test("Release references accept IDs and exact HTTPS release URLs only")
    func releaseReferenceValidation() {
        let id = "24b599bb-f4d5-4e66-86b6-056ea453fb3c"
        #expect(MetadataLookupService.musicBrainzReleaseID(from: id.uppercased()) == id)
        #expect(MetadataLookupService.musicBrainzReleaseID(from: "https://www.musicbrainz.org/release/\(id)/") == id)
        #expect(MetadataLookupService.musicBrainzReleaseID(from: "https://musicbrainz.org/release-group/\(id)") == nil)
        #expect(MetadataLookupService.musicBrainzReleaseID(from: "http://musicbrainz.org/release/\(id)") == nil)
        #expect(MetadataLookupService.musicBrainzReleaseID(from: "not a release") == nil)
    }

    @Test("An invalid manual release is rejected before any network request")
    func invalidReleaseOverrideIsRejected() async {
        let service = MetadataLookupService(rateLimiter: MusicBrainzRateLimiter(minimumInterval: 0)) { _ in
            Issue.record("Network should not be used for an invalid release URL")
            throw MetadataLookupError.invalidResponse
        }

        await #expect(throws: MetadataLookupError.invalidReleaseReference) {
            _ = try await service.lookup(
                releaseReference: "https://musicbrainz.org/recording/24b599bb-f4d5-4e66-86b6-056ea453fb3c",
                artist: "Wilson Phillips",
                title: "Hold On"
            )
        }
    }

    @Test("Lookup reports no match without making secondary requests")
    func lookupReportsNoMatch() async throws {
        let service = MetadataLookupService(
            rateLimiter: MusicBrainzRateLimiter(minimumInterval: 0)
        ) { request in
            let data = Data(#"{"recordings":[]}"#.utf8)
            return (data, Self.response(url: request.url!, status: 200))
        }

        await #expect(throws: MetadataLookupError.noConfidentMatch) {
            _ = try await service.lookup(artist: "Unknown", title: "Missing")
        }
    }

    @Test("Lookup returns weak matches for review instead of failing")
    func lookupReturnsReviewCandidate() async throws {
        let recorder = WeakLookupRequestRecorder()
        let service = MetadataLookupService(
            rateLimiter: MusicBrainzRateLimiter(minimumInterval: 0),
            userAgent: "TagMasonTests/1.0 (test@example.com)"
        ) { request in
            try await recorder.response(for: request)
        }

        let match = try await service.lookup(artist: "Miley Cyrus", title: "Watermelon Sugar Sky")

        #expect(match.title == "Watermelon Sugar")
        #expect(match.artist == "Harry Styles")
        #expect(match.album == "Fine Line")
        #expect(match.confidence >= 0.42)
        #expect(match.confidence < 0.78)
    }

    @Test("Lookup retries a transient service response before reporting the result")
    func lookupRetriesTransientFailure() async throws {
        let responder = TransientLookupResponder()
        let service = MetadataLookupService(
            rateLimiter: MusicBrainzRateLimiter(minimumInterval: 0)
        ) { request in
            await responder.response(for: request)
        }

        await #expect(throws: MetadataLookupError.noConfidentMatch) {
            _ = try await service.lookup(artist: "Unknown", title: "Missing")
        }
        #expect(await responder.requestCount == 3)
    }

    @Test("Application planner fills blanks and preserves existing values by default")
    func plannerPreservesExistingMetadata() throws {
        let oldArtwork = try EmbeddedArtwork.imported(from: Self.pixelPNG)
        var metadata = AudioMetadata.empty
        metadata.title = "Ghetto"
        metadata.artist = "Akon"
        metadata.album = "My Existing Album"
        metadata.year = 2020
        metadata.artworks = [oldArtwork]
        let file = AudioFile(url: URL(fileURLWithPath: "/Music/Akon - Ghetto.mp4"), metadata: metadata)
        let match = makeMatch(artwork: oldArtwork)

        let plan = CatalogMetadataApplicationPlanner.plan(
            files: [file],
            proposals: [CatalogMetadataProposal(fileURL: file.url, match: match)],
            options: CatalogMetadataApplicationOptions()
        )

        let update = try #require(plan.first)
        #expect(update.values[.album] == nil)
        #expect(update.values[.year] == nil)
        #expect(update.values[.trackNumber] == "5")
        #expect(update.values[.totalTracks] == "15")
        #expect(update.values[.genre] == "Contemporary R&B")
        #expect(update.artwork == nil)
    }

    @Test("Application planner can replace selected existing fields and artwork")
    func plannerCanReplaceMetadata() throws {
        let artwork = try EmbeddedArtwork.imported(from: Self.pixelPNG)
        var metadata = AudioMetadata.empty
        metadata.title = "Ghetto"
        metadata.artist = "Akon"
        metadata.album = "Old"
        metadata.year = 2020
        metadata.genre = "Old Genre"
        metadata.artworks = [artwork]
        let file = AudioFile(url: URL(fileURLWithPath: "/Music/Akon - Ghetto.mp4"), metadata: metadata)
        var options = CatalogMetadataApplicationOptions()
        options.onlyFillMissing = false
        options.replaceExistingArtwork = true

        let update = try #require(CatalogMetadataApplicationPlanner.plan(
            files: [file],
            proposals: [CatalogMetadataProposal(fileURL: file.url, match: makeMatch(artwork: artwork))],
            options: options
        ).first)

        #expect(update.values[.album] == "Trouble")
        #expect(update.values[.year] == "2004")
        #expect(update.values[.genre] == "Contemporary R&B")
        #expect(update.artwork == artwork)
    }

    private func makeMatch(artwork: EmbeddedArtwork?) -> CatalogMetadataMatch {
        CatalogMetadataMatch(
            recordingID: "recording-studio",
            releaseGroupID: "group-trouble",
            artist: "Akon",
            title: "Ghetto",
            album: "Trouble",
            trackNumber: 5,
            totalTracks: 15,
            year: 2004,
            genre: "Contemporary R&B",
            artwork: artwork,
            confidence: 0.98
        )
    }

    fileprivate static func response(url: URL, status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
    }

    fileprivate static let pixelPNG = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M/wHwAE/wJ/l7y9WQAAAABJRU5ErkJggg=="
    )!
}

private final class MusicBrainzFixtureBundleToken {}

private actor LookupRequestRecorder {
    private(set) var requests: [URLRequest] = []

    func response(for request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        guard let url = request.url else { throw MetadataLookupError.invalidResponse }
        if url.host == "coverartarchive.org" {
            return (MetadataLookupServiceTests.pixelPNG, MetadataLookupServiceTests.response(url: url, status: 200))
        }
        if url.path == "/ws/2/release-group/group-trouble" {
            let json = #"{"genres":[{"name":"hip hop","count":3},{"name":"contemporary r&b","count":8}]}"#
            return (Data(json.utf8), MetadataLookupServiceTests.response(url: url, status: 200))
        }
        let json = #"""
        {
          "recordings": [
            {
              "id": "recording-live", "score": 100, "title": "Ghetto", "length": 244000,
              "disambiguation": "live", "first-release-date": "2011",
              "artist-credit": [{"name":"Akon"}],
              "releases": [{
                "id":"release-live", "title":"Live Bootleg", "status":"Bootleg", "date":"2011",
                "track-count":10,
                "release-group":{"id":"group-live","title":"Live Bootleg","primary-type":"Album","secondary-types":[]},
                "media":[{"track-count":10,"track-offset":2,"tracks":[{"number":"3","title":"Ghetto"}]}]
              }]
            },
            {
              "id": "recording-studio", "score": 97, "title": "Ghetto", "length": 244000,
              "first-release-date": "2004-12-21",
              "artist-credit": [{"name":"Akon"}],
              "releases": [{
                "id":"release-trouble", "title":"Trouble", "status":"Official", "date":"2004-12-21",
                "track-count":15,
                "release-group":{"id":"group-trouble","title":"Trouble","primary-type":"Album","secondary-types":[]},
                "media":[{"track-count":15,"track-offset":4,"tracks":[{"number":"5","title":"Ghetto"}]}]
              }]
            }
          ]
        }
        """#
        return (Data(json.utf8), MetadataLookupServiceTests.response(url: url, status: 200))
    }
}

private actor TransientLookupResponder {
    private(set) var requestCount = 0

    func response(for request: URLRequest) -> (Data, URLResponse) {
        requestCount += 1
        let url = request.url!
        if requestCount == 1 {
            let response = HTTPURLResponse(
                url: url,
                statusCode: 503,
                httpVersion: "HTTP/1.1",
                headerFields: ["Retry-After": "0"]
            )!
            return (Data(), response)
        }
        return (
            Data(#"{"recordings":[]}"#.utf8),
            MetadataLookupServiceTests.response(url: url, status: 200)
        )
    }
}

private actor WeakLookupRequestRecorder {
    private(set) var requests: [URLRequest] = []

    func response(for request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        guard let url = request.url else { throw MetadataLookupError.invalidResponse }
        if url.host == "coverartarchive.org" {
            return (Data(), MetadataLookupServiceTests.response(url: url, status: 404))
        }
        if url.path == "/ws/2/release-group/group-fine-line" {
            return (Data(#"{"genres":[]}"#.utf8), MetadataLookupServiceTests.response(url: url, status: 200))
        }
        let json = #"""
        {
          "recordings": [{
            "id": "recording-watermelon-sugar", "score": 100, "title": "Watermelon Sugar", "length": 174000,
            "first-release-date": "2019-11-16",
            "artist-credit": [{"name":"Harry Styles"}],
            "releases": [{
              "id":"release-fine-line", "title":"Fine Line", "status":"Official", "date":"2019-12-13",
              "track-count":12,
              "release-group":{"id":"group-fine-line","title":"Fine Line","primary-type":"Album","secondary-types":[]},
              "media":[{"track-count":12,"track-offset":6,"tracks":[{"number":"7","title":"Watermelon Sugar"}]}]
            }]
          }]
        }
        """#
        return (Data(json.utf8), MetadataLookupServiceTests.response(url: url, status: 200))
    }
}

private actor ManualReleaseRequestRecorder {
    private(set) var requests: [URLRequest] = []

    func response(for request: URLRequest) throws -> (Data, URLResponse) {
        requests.append(request)
        guard let url = request.url else { throw MetadataLookupError.invalidResponse }
        if url.host == "coverartarchive.org" {
            return (MetadataLookupServiceTests.pixelPNG, MetadataLookupServiceTests.response(url: url, status: 200))
        }
        if url.path == "/ws/2/release-group/2c022a7c-8b15-3dc0-af9e-ce76f8f8ade5" {
            return (
                Data(#"{"genres":[{"name":"pop","count":12}]}"#.utf8),
                MetadataLookupServiceTests.response(url: url, status: 200)
            )
        }
        let json = #"""
        {
          "id":"24b599bb-f4d5-4e66-86b6-056ea453fb3c",
          "title":"Hold On", "status":"Official", "date":"1990", "track-count":3,
          "artist-credit":[{"name":"Wilson Phillips"}],
          "release-group":{
            "id":"2c022a7c-8b15-3dc0-af9e-ce76f8f8ade5", "title":"Hold On",
            "primary-type":"Single", "first-release-date":"1990"
          },
          "media":[{
            "track-count":3,
            "tracks":[
              {
                "position":1, "number":"1", "title":"Hold On", "length":267000,
                "recording":{
                  "id":"7ea78451-85a3-47bc-a713-b24fb107f85a", "title":"Hold On", "length":263893,
                  "artist-credit":[{"name":"Wilson Phillips"}]
                }
              },
              {"position":2, "number":"2", "title":"Over and Over", "length":260000,
               "recording":{"id":"32ebef34-50c4-4eb1-a931-d3b3d3f3abc1", "title":"Over and Over"}},
              {"position":3, "number":"3", "title":"A Reason to Believe", "length":250000,
               "recording":{"id":"d95fc269-7364-4cf3-a6bd-7862ba195df3", "title":"A Reason to Believe"}}
            ]
          }]
        }
        """#
        return (Data(json.utf8), MetadataLookupServiceTests.response(url: url, status: 200))
    }
}
