import AppKit
import CoreLocation
import MapKit
import SwiftUI

/// Dedicated workspace that shows a MapKit map. Opens from right-click menus, contacts, and map links.
struct MapWorkspaceView: View {
    @EnvironmentObject private var appearance: AppearanceSettings
    @ObservedObject private var session = MapSessionController.shared

    @State private var searchText = ""

    var body: some View {
        VStack(spacing: 0) {
            chromeBar
            ZStack {
                Map(position: $session.cameraPosition) {
                    if let pin = session.pin {
                        Marker(session.query.isEmpty ? "Location" : session.query, coordinate: pin.coordinate)
                            .tint(appearance.accentColor)
                    }
                }
                .mapStyle(.standard)
                .mapControls {
                    MapCompass()
                    MapScaleView()
                }

                if session.isGeocoding {
                    ProgressView("Finding address…")
                        .padding(14)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(appearance.windowBackground)
        .onAppear {
            if !session.query.isEmpty {
                searchText = session.query
            }
        }
        .onChange(of: session.query) { _, newValue in
            if searchText != newValue {
                searchText = newValue
            }
        }
    }

    private var chromeBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "map.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(appearance.mailboxIconColor)

            Text("Map")
                .font(appearance.uiFontHeadline)

            TextField("Search address", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .onSubmit { goToSearch() }

            Button("Go") { goToSearch() }
                .buttonStyle(.borderedProminent)
                .disabled(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.isGeocoding)

            if let status = session.statusMessage {
                Text(status)
                    .font(appearance.uiFontCaption)
                    .foregroundStyle(
                        session.lastError == nil
                            ? AnyShapeStyle(Color.secondary)
                            : AnyShapeStyle(Color.red)
                    )
                    .lineLimit(1)
                    .help(status)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(appearance.themeTemplate.chromeBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(appearance.themeTemplate.hairline)
                .frame(height: 1)
        }
    }

    private func goToSearch() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        MapSessionController.shared.openAddress(query)
    }
}

@MainActor
final class MapSessionController: ObservableObject {
    static let shared = MapSessionController()

    /// Street / place query shown in the chrome and used for geocoding.
    @Published private(set) var query: String = ""
    /// Default start: Reno, NV, a couple zoom clicks out from downtown (metro overview).
    @Published var cameraPosition: MapCameraPosition = .region(
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 39.5296, longitude: -119.8138),
            span: MKCoordinateSpan(latitudeDelta: 0.28, longitudeDelta: 0.28)
        )
    )
    @Published private(set) var pin: MapPin?
    @Published private(set) var isGeocoding = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var lastError: String?

    /// Zoomed-in span when opening a specific address (~street-level).
    private static let focusedSpan = MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)

    private var searchGeneration = 0
    private var activeSearch: MKLocalSearch?

    private init() {}

    /// Look up an address and zoom/center the map on the result.
    func openAddress(_ raw: String) {
        let address = Self.normalizedQuery(raw)
        guard !address.isEmpty else { return }

        query = address
        statusMessage = "Looking up…"
        lastError = nil
        isGeocoding = true

        searchGeneration += 1
        let generation = searchGeneration
        activeSearch?.cancel()

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = address
        let search = MKLocalSearch(request: request)
        activeSearch = search
        search.start { [weak self] response, error in
            Task { @MainActor in
                guard let self, generation == self.searchGeneration else { return }
                self.isGeocoding = false
                self.activeSearch = nil
                if let error {
                    self.lastError = error.localizedDescription
                    self.statusMessage = "Couldn’t find that address"
                    return
                }
                guard let item = response?.mapItems.first else {
                    self.lastError = "No results"
                    self.statusMessage = "No map results"
                    return
                }
                let coordinate = item.placemark.coordinate
                self.pin = MapPin(id: UUID(), coordinate: coordinate, title: address)
                withAnimation(.easeInOut(duration: 0.45)) {
                    self.cameraPosition = .region(
                        MKCoordinateRegion(center: coordinate, span: Self.focusedSpan)
                    )
                }
                let label = [
                    item.name,
                    item.placemark.locality,
                    item.placemark.administrativeArea
                ]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                self.statusMessage = label.isEmpty ? "Centered on address" : label.joined(separator: ", ")
                self.lastError = nil
            }
        }
    }

    /// Geocode + ask ContentView to switch to the Map workspace.
    func revealAddress(_ raw: String) {
        let address = Self.normalizedQuery(raw)
        guard !address.isEmpty else { return }
        openAddress(address)
        NotificationCenter.default.post(
            name: .dagoMailOpenMapAddress,
            object: nil,
            userInfo: ["address": address]
        )
    }

    /// What kind of highlighted text the context menu should offer actions for.
    enum SelectionKind {
        case address
        case phone
        case website
    }

    nonisolated static func selectionKind(for text: String) -> SelectionKind? {
        // Phone before address — both contain digits.
        if looksLikePhoneNumber(text) { return .phone }
        if looksLikePostalAddress(text) { return .address }
        if looksLikeWebsite(text) { return .website }
        return nil
    }

    /// Open DuckDuckGo in the Browser workspace for `query`.
    func openWebSearch(_ query: String) {
        let q = Self.normalizedQuery(query)
        guard !q.isEmpty else { return }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "duckduckgo.com"
        components.path = "/"
        components.queryItems = [URLQueryItem(name: "q", value: q)]
        if let url = components.url {
            NotificationCenter.default.post(
                name: .dagoMailOpenBrowserURL,
                object: nil,
                userInfo: ["url": url.absoluteString]
            )
        }
    }

    /// Right-click **Search for Company Website** (address or phone).
    func searchForCompanyWebsite(_ raw: String) {
        let query = Self.normalizedQuery(raw)
        guard !query.isEmpty else { return }
        openWebSearch("\(query) company website")
    }

    /// Right-click **Show / Find on Map** — zoom to the place tied to the selection.
    func findOnMap(_ raw: String) {
        let query = Self.normalizedQuery(raw)
        guard !query.isEmpty else { return }
        switch Self.selectionKind(for: query) {
        case .phone:
            // Local search often resolves business phones; also try “address” phrasing.
            revealAddress("\(query) address")
        case .website:
            revealAddress(Self.mapQuery(forSelection: query))
        case .address, .none:
            revealAddress(Self.mapQuery(forSelection: query))
        }
    }

    /// Open a website selection in Browser (adds https if needed).
    func openWebsiteSelection(_ raw: String) {
        let trimmed = Self.normalizedQuery(raw)
        guard !trimmed.isEmpty else { return }
        let lower = trimmed.lowercased()
        let absolute = (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
            ? trimmed
            : "https://\(trimmed)"
        NotificationCenter.default.post(
            name: .dagoMailOpenBrowserURL,
            object: nil,
            userInfo: ["url": absolute]
        )
    }

    /// Combined Search (web + map) — kept for callers that want both at once.
    func searchSelection(_ raw: String) {
        let query = Self.normalizedQuery(raw)
        guard !query.isEmpty else { return }
        if Self.looksLikeWebsite(query) {
            openWebsiteSelection(query)
        } else {
            searchForCompanyWebsite(query)
        }
        findOnMap(query)
    }

    /// Heuristic: selected email text that looks like a street / postal address (not an email or URL).
    nonisolated static func looksLikePostalAddress(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 8, trimmed.count <= 240 else { return false }
        if trimmed.contains("@") { return false }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
            return false
        }
        guard trimmed.contains(where: \.isNumber) else { return false }
        guard trimmed.contains(where: \.isLetter) else { return false }
        let words = trimmed.split { $0.isWhitespace || $0 == "," || $0 == "\n" }.filter { !$0.isEmpty }
        return words.count >= 2
    }

    /// Digits-heavy selection that looks like a phone number (not a URL or email).
    nonisolated static func looksLikePhoneNumber(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 32 else { return false }
        if trimmed.contains("@") { return false }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
            return false
        }
        let allowed = CharacterSet(charactersIn: "0123456789+()- ./")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        let digits = trimmed.filter(\.isNumber)
        return digits.count >= 7 && digits.count <= 15
    }

    /// Selection that looks like a website / domain (not an email address).
    nonisolated static func looksLikeWebsite(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 200 else { return false }
        if trimmed.contains("@") { return false }
        if trimmed.contains(where: \.isWhitespace) { return false }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
            return true
        }
        guard trimmed.contains("."), trimmed.contains(where: \.isLetter) else { return false }
        let withScheme = lower.hasPrefix("http") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: withScheme), let host = url.host, host.contains(".") else {
            return false
        }
        return host.contains(where: \.isLetter)
    }

    nonisolated static func isSearchableSelection(_ text: String) -> Bool {
        selectionKind(for: text) != nil
    }

    /// Place query for MapKit: keep addresses/phones as-is; strip scheme/www from sites.
    nonisolated static func mapQuery(forSelection text: String) -> String {
        let trimmed = normalizedQuery(text)
        guard looksLikeWebsite(trimmed) else { return trimmed }
        return hostLabel(from: trimmed) ?? trimmed
    }

    nonisolated static func hostLabel(from text: String) -> String? {
        var candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = candidate.lowercased()
        if !lower.hasPrefix("http://"), !lower.hasPrefix("https://") {
            candidate = "https://\(candidate)"
        }
        guard let url = URL(string: candidate), var host = url.host, !host.isEmpty else {
            return nil
        }
        if host.lowercased().hasPrefix("www.") {
            host = String(host.dropFirst(4))
        }
        return host
    }

    nonisolated static func normalizedQuery(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Pull a place query out of common maps URLs (Apple / Google).
    nonisolated static func addressQuery(fromMapURL url: URL) -> String? {
        let host = (url.host ?? "").lowercased()
        let path = url.path
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        if host.contains("maps.apple.com") || host == "maps.apple.com" {
            if let q = items.first(where: { $0.name == "q" || $0.name == "address" })?.value,
               !q.isEmpty {
                return q
            }
        }

        if host.contains("google.") && (path.contains("/maps") || host.contains("maps.google")) {
            if let q = items.first(where: { $0.name == "q" || $0.name == "query" })?.value,
               !q.isEmpty {
                return q
            }
            // /maps/place/Some+Place/@lat,lng
            if let range = path.range(of: "/place/") {
                let rest = String(path[range.upperBound...])
                let place = rest.split(separator: "/").first.map(String.init) ?? rest
                let decoded = place.removingPercentEncoding?.replacingOccurrences(of: "+", with: " ")
                if let decoded, !decoded.isEmpty, !decoded.hasPrefix("@") {
                    return decoded
                }
            }
        }

        if url.scheme?.lowercased() == "maps" {
            if let q = items.first(where: { $0.name == "q" || $0.name == "address" })?.value,
               !q.isEmpty {
                return q
            }
        }
        return nil
    }
}

struct MapPin: Identifiable, Equatable {
    let id: UUID
    let coordinate: CLLocationCoordinate2D
    let title: String

    static func == (lhs: MapPin, rhs: MapPin) -> Bool {
        lhs.id == rhs.id
            && lhs.coordinate.latitude == rhs.coordinate.latitude
            && lhs.coordinate.longitude == rhs.coordinate.longitude
            && lhs.title == rhs.title
    }
}
