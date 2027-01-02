import CoreLocation
import MapKit
import SwiftUI

/// Looks up calendar event locations with MapKit and keeps the best place result.
@MainActor
final class EventLocationLookup: NSObject, ObservableObject {
    struct Suggestion: Equatable {
        var title: String
        var subtitle: String

        var label: String {
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedSubtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedSubtitle.isEmpty { return trimmedTitle }
            if trimmedTitle.isEmpty { return trimmedSubtitle }
            if trimmedSubtitle.localizedCaseInsensitiveContains(trimmedTitle) {
                return trimmedSubtitle
            }
            return "\(trimmedTitle), \(trimmedSubtitle)"
        }
    }

    @Published private(set) var suggestion: Suggestion?
    @Published private(set) var pin: MapPin?
    @Published var cameraPosition: MapCameraPosition = .automatic
    @Published private(set) var isLookingUp = false

    var hasMap: Bool { pin != nil }

    var suggestionLabel: String {
        suggestion?.label ?? ""
    }

    /// True when the best suggestion is a real place the user can accept.
    func showsSuggestion(for typed: String) -> Bool {
        guard let suggestion else { return false }
        let label = suggestion.label
        guard !label.isEmpty else { return false }
        let current = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if current.isEmpty { return false }
        return label.caseInsensitiveCompare(current) != .orderedSame
    }

    private static let focusedSpan = MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)

    private let completer = MKLocalSearchCompleter()
    private var lookupGeneration = 0
    private var debounceTask: Task<Void, Never>?
    private var activeSearch: MKLocalSearch?
    private var pendingCompletion: MKLocalSearchCompletion?
    private var acceptedLabel = ""
    private var suppressSuggestions = false

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    /// Called as the Location field changes. Offers the best MapKit match.
    func locationDidChange(_ raw: String) {
        let query = MapSessionController.normalizedQuery(raw)
        debounceTask?.cancel()
        lookupGeneration += 1
        let generation = lookupGeneration
        activeSearch?.cancel()
        activeSearch = nil
        pendingCompletion = nil

        if query.isEmpty {
            suggestion = nil
            pin = nil
            isLookingUp = false
            acceptedLabel = ""
            suppressSuggestions = false
            completer.queryFragment = ""
            return
        }

        if suppressSuggestions, query.caseInsensitiveCompare(acceptedLabel) == .orderedSame {
            suggestion = nil
            if pin == nil {
                resolve(query: query, fillSuggestion: false, generation: generation)
            }
            return
        }

        suppressSuggestions = false
        isLookingUp = true
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, generation == self.lookupGeneration else { return }
                self.completer.queryFragment = query
                self.searchPlaces(query: query, generation: generation, fillSuggestionIfEmpty: true)
            }
        }
    }

    /// Resolve a saved location when the event editor opens.
    func resolveSavedLocation(_ raw: String) {
        let query = MapSessionController.normalizedQuery(raw)
        debounceTask?.cancel()
        lookupGeneration += 1
        let generation = lookupGeneration
        activeSearch?.cancel()
        suggestion = nil
        suppressSuggestions = true
        acceptedLabel = query
        guard !query.isEmpty else {
            pin = nil
            isLookingUp = false
            return
        }
        isLookingUp = true
        resolve(query: query, fillSuggestion: false, generation: generation)
    }

    /// Accept the best suggestion, fill Location with the fuller address, and show the map.
    func acceptSuggestion() -> String? {
        guard let suggestion else { return nil }
        let label = suggestion.label
        guard !label.isEmpty else { return nil }
        acceptedLabel = label
        suppressSuggestions = true
        self.suggestion = nil
        lookupGeneration += 1
        let generation = lookupGeneration
        isLookingUp = true
        if let completion = pendingCompletion {
            resolve(completion: completion, fallback: label, generation: generation)
        } else {
            resolve(query: label, fillSuggestion: false, generation: generation)
        }
        return label
    }

    private func searchPlaces(query: String, generation: Int, fillSuggestionIfEmpty: Bool) {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        let search = MKLocalSearch(request: request)
        activeSearch = search
        search.start { [weak self] response, _ in
            Task { @MainActor in
                guard let self, generation == self.lookupGeneration else { return }
                self.activeSearch = nil
                if let item = response?.mapItems.first {
                    if fillSuggestionIfEmpty, self.suggestion == nil, !self.suppressSuggestions {
                        self.suggestion = Self.suggestion(from: item, query: query)
                    }
                    let pinTitle = self.suggestion?.label ?? query
                    self.apply(item: item, title: pinTitle)
                } else if fillSuggestionIfEmpty, self.suggestion == nil, !self.suppressSuggestions {
                    // Completer can still arrive; leave looking-up until it finishes or times out.
                }
                if self.suggestion != nil || self.pin != nil || !fillSuggestionIfEmpty {
                    self.isLookingUp = false
                }
            }
        }
    }

    private func resolve(query: String, fillSuggestion: Bool, generation: Int) {
        searchPlaces(query: query, generation: generation, fillSuggestionIfEmpty: fillSuggestion)
    }

    private func resolve(completion: MKLocalSearchCompletion, fallback: String, generation: Int) {
        let request = MKLocalSearch.Request(completion: completion)
        let search = MKLocalSearch(request: request)
        activeSearch?.cancel()
        activeSearch = search
        search.start { [weak self] response, _ in
            Task { @MainActor in
                guard let self, generation == self.lookupGeneration else { return }
                self.activeSearch = nil
                if let item = response?.mapItems.first {
                    self.apply(item: item, title: fallback)
                    self.isLookingUp = false
                } else {
                    self.resolve(query: fallback, fillSuggestion: false, generation: generation)
                }
            }
        }
    }

    private func apply(item: MKMapItem, title: String) {
        let coordinate = item.placemark.coordinate
        guard CLLocationCoordinate2DIsValid(coordinate) else { return }
        let label = title.isEmpty ? (item.name ?? "Location") : title
        pin = MapPin(id: UUID(), coordinate: coordinate, title: label)
        cameraPosition = .region(MKCoordinateRegion(center: coordinate, span: Self.focusedSpan))
    }

    private static func suggestion(from item: MKMapItem, query: String) -> Suggestion {
        let name = (item.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let address = (item.placemark.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty {
            if name.isEmpty || address.localizedCaseInsensitiveContains(name) {
                return Suggestion(title: address, subtitle: "")
            }
            return Suggestion(title: name, subtitle: address)
        }
        if !name.isEmpty {
            return Suggestion(title: name, subtitle: "")
        }
        return Suggestion(title: query, subtitle: "")
    }

    private static func suggestion(from completion: MKLocalSearchCompletion) -> Suggestion {
        Suggestion(
            title: completion.title,
            subtitle: completion.subtitle
        )
    }
}

extension EventLocationLookup: MKLocalSearchCompleterDelegate {
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results
        Task { @MainActor in
            guard !self.suppressSuggestions else { return }
            guard let first = results.first else {
                if self.suggestion == nil {
                    self.isLookingUp = false
                }
                return
            }
            self.pendingCompletion = first
            self.suggestion = Self.suggestion(from: first)
            self.isLookingUp = false
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            if self.suggestion == nil {
                self.isLookingUp = false
            }
        }
    }
}

/// Inline event-location map with a pin and an expand control.
struct EventLocationMapPane: View {
    @ObservedObject var lookup: EventLocationLookup
    var accent: Color
    var expanded: Bool
    var onExpand: () -> Void
    var onCloseExpanded: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Map(position: $lookup.cameraPosition) {
                if let pin = lookup.pin {
                    Marker(pin.title.isEmpty ? "Location" : pin.title, coordinate: pin.coordinate)
                        .tint(accent)
                }
            }
            .mapStyle(.standard)
            .mapControls {
                if expanded {
                    MapCompass()
                    MapScaleView()
                }
            }

            if expanded {
                Button("Close", action: onCloseExpanded)
                    .buttonStyle(.borderedProminent)
                    .padding(10)
                    .help("Close map")
                    .accessibilityIdentifier("calendar-event-map-close")
            } else {
                Button(action: onExpand) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(7)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(8)
                .help("Expand map")
                .accessibilityIdentifier("calendar-event-map-expand")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: expanded ? 12 : 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: expanded ? 12 : 8, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 1)
        }
        .accessibilityIdentifier(expanded ? "calendar-event-map-expanded" : "calendar-event-map")
    }
}
