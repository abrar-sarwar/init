import Foundation
import InItCore

#if os(iOS) && canImport(MapKit)
    import MapKit

    /// Looks up places by name with MapKit so a gym can be saved without sharing the user's location.
    public struct MapKitPlaceSearch: PlaceSearching {
        public init() {}

        @MainActor
        public func search(_ query: String) async throws -> [PlaceResult] {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2 else { return [] }
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = trimmed
            request.resultTypes = [.pointOfInterest, .address]
            let response = try await MKLocalSearch(request: request).start()
            return response.mapItems.prefix(12).map { item in
                let coordinate = item.placemark.coordinate
                return PlaceResult(
                    name: item.name ?? "Unnamed place",
                    subtitle: item.placemark.title ?? "",
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude
                )
            }
        }
    }
#endif
