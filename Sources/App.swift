import SwiftUI
import MapKit
import CoreLocation

@main
struct BusBaiaMareApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                WalkView().tabItem { Label("À pied", systemImage: "figure.walk") }
                LinesView().tabItem { Label("Lignes", systemImage: "bus") }
            }
        }
    }
}

final class Locator: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published var here: CLLocationCoordinate2D?
    @Published var denied = false

    override init() {
        super.init()
        manager.delegate = self
        manager.distanceFilter = 10
    }
    func start() { manager.requestWhenInUseAuthorization() }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        denied = m.authorizationStatus == .denied || m.authorizationStatus == .restricted
        if m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways {
            m.startUpdatingLocation()
        }
    }
    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        here = l.last?.coordinate
    }
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}

private let center = CLLocationCoordinate2D(latitude: 47.6573, longitude: 23.5681)
private let city = MKCoordinateRegion(center: center, latitudinalMeters: 8000, longitudinalMeters: 8000)

struct WalkView: View {
    @StateObject private var locator = Locator()
    @State private var camera: MapCameraPosition = .region(city)
    @State private var query = ""
    @State private var places: [MKMapItem] = []
    @State private var selected: MKMapItem?
    @State private var route: MKRoute?
    @State private var message = "Cherchez un lieu, puis touchez son repère."

    var body: some View {
        Map(position: $camera, selection: $selected) {
            UserAnnotation()
            ForEach(places, id: \.self) { Marker(item: $0).tag($0) }
            if let route { MapPolyline(route.polyline).stroke(.blue, lineWidth: 6) }
        }
        .mapControls { MapUserLocationButton() }
        .safeAreaInset(edge: .top) {
            HStack {
                TextField("Où allez-vous ?", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.search)
                    .onSubmit { search() }
                Button("Arrêts proches") { nearby() }.buttonStyle(.borderedProminent)
            }
            .padding()
            .background(.bar)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Text(locator.denied ? "Activez la localisation dans Réglages." : message)
                if route != nil, let selected {
                    Button("Me guider dans Plans") {
                        selected.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .frame(maxWidth: .infinity)
            .padding()
            .background(.bar)
        }
        .onAppear { locator.start() }
        .onChange(of: selected) { _, item in
            route = nil
            if let item { walk(to: item) }
        }
    }

    private func search() {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = city
        show(MKLocalSearch(request: request))
    }

    private func nearby() {
        guard let here = locator.here else { message = "Position pas encore disponible."; return }
        let request = MKLocalPointsOfInterestRequest(center: here, radius: 800)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.publicTransport])
        show(MKLocalSearch(request: request))
    }

    private func show(_ search: MKLocalSearch) {
        selected = nil
        route = nil
        Task {
            places = (try? await search.start())?.mapItems ?? []
            message = places.isEmpty ? "Aucun résultat dans Plans." : "Touchez un repère pour y aller à pied."
            camera = .automatic
        }
    }

    private func walk(to item: MKMapItem) {
        guard locator.here != nil else { message = "Position pas encore disponible."; return }
        let request = MKDirections.Request()
        request.source = MKMapItem.forCurrentLocation()
        request.destination = item
        request.transportType = .walking
        Task {
            let found = try? await MKDirections(request: request).calculate().routes.first
            guard selected == item else { return }
            route = found
            if let found {
                message = "\(item.name ?? "Destination") : \(Int((found.expectedTravelTime / 60).rounded())) min, \(Int(found.distance)) m à pied"
            } else {
                message = "Itinéraire à pied indisponible."
            }
        }
    }
}

struct BusLine: Identifiable {
    let id: String
    let route: String
}

private let lines: [BusLine] = [
    "1|E.P. Săsar ⇆ Bifurcație Baraj", "3/11|URBIS ⇆ Unic", "4|Dorna ⇆ Grănicerilor",
    "5|URBIS ⇆ Castel", "5/7|URBIS ⇆ Castel ⇆ Băița", "6|Baia Mare ⇆ Bușag ⇆ Merișor",
    "7|Autogară ⇆ Băița", "8|Baia Mare ⇆ Baia Sprie", "9|Dorna ⇆ Colonia Topitorilor",
    "10|Gara CFR → Stadion", "12|Baia Mare ⇆ Lăpușel", "12/27|Baia Mare ⇆ Bozânta Mică ⇆ Lăpușel",
    "13|Baia Mare ⇆ Nistru", "14|Baia Mare ⇆ Satu Nou de Sus", "16/26|Baia Mare ⇆ Chechiș",
    "17/23|Baia Mare ⇆ Sacalașeni", "18|Baia Mare ⇆ Firiza", "21|Baia Sprie ⇆ Chiuzbaia",
    "22|Baia Mare ⇆ Unguraș", "24|Baia Mare ⇆ Mocira", "50|Gara CFR ⇆ URBIS (trolleybus)",
    "54|Auchan ⇆ Piața Izvoare (trolleybus)"
].map { (text: String) -> BusLine in
    let p = text.split(separator: "|").map(String.init)
    return BusLine(id: p[0], route: p[1])
}

struct LinesView: View {
    @AppStorage("fav") private var stored = ""
    @State private var query = ""

    private var favorites: Set<String> { Set(stored.split(separator: ",").map(String.init)) }
    private var shown: [BusLine] {
        let found = lines.filter { query.isEmpty || "\($0.id) \($0.route)".localizedStandardContains(query) }
        return found.filter { favorites.contains($0.id) } + found.filter { !favorites.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(shown) { line in
                        HStack {
                            Text(line.id).bold().frame(width: 52)
                            Text(line.route)
                            Spacer()
                            Button {
                                stored = favorites.symmetricDifference([line.id]).joined(separator: ",")
                            } label: {
                                Image(systemName: favorites.contains(line.id) ? "star.fill" : "star")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Favori, ligne \(line.id)")
                        }
                    }
                } footer: {
                    Text("Liste partielle tirée de Moovit (décembre 2026). Billets : application 24pay.")
                }
                Link("Horaires et tarifs sur le site d’URBIS", destination: URL(string: "https://urbisbaiamare.ro")!)
            }
            .navigationTitle("Bus Baia Mare")
            .searchable(text: $query, prompt: "Ligne ou destination")
        }
    }
}
