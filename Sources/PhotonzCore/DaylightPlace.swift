import Foundation

// MARK: - Where on Earth, and when

/// A place on Earth a model stands: its name, where it is, and whose clocks
/// it keeps.
public struct DaylightPlace: Hashable, Codable, Sendable {
    public var name: String
    /// Degrees, north and east positive.
    public var latitude: Double
    public var longitude: Double
    /// The clocks it keeps, by the time zone's own name ("Europe/Paris").
    /// Empty keeps the sun's own hours, rounded to the nearest whole hour
    /// from Greenwich.
    public var timeZone: String

    public init(name: String, latitude: Double, longitude: Double, timeZone: String = "") {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.timeZone = timeZone
    }

    /// A place by its city's name, or by "latitude, longitude".
    public init?(named text: String) {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]) {
            guard (-90...90).contains(lat), (-180...180).contains(lon) else { return nil }
            self.init(name: Self.words(latitude: lat, longitude: lon), latitude: lat, longitude: lon)
            return
        }
        guard let found = Self.search(text).first else { return nil }
        self = found
    }

    /// "47.61 N, 122.33 W".
    static func words(latitude: Double, longitude: Double) -> String {
        func one(_ v: Double, _ plus: String, _ minus: String) -> String {
            String(format: "%.2f %@", locale: Locale(identifier: "en_US_POSIX"), abs(v), v < 0 ? minus : plus)
        }
        return one(latitude, "N", "S") + ", " + one(longitude, "E", "W")
    }

    static func plain(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    /// The cities whose name has `text` in it, those starting with it first.
    public static func search(_ text: String) -> [DaylightPlace] {
        let key = plain(text)
        guard !key.isEmpty else { return cities }
        let named = cities.map { ($0, plain($0.name)) }
        return named.filter { $0.1.hasPrefix(key) }.map(\.0)
            + named.filter { !$0.1.hasPrefix(key) && $0.1.contains(key) }.map(\.0)
    }

    public static let standard = DaylightPlace(name: "San Francisco", latitude: 37.77, longitude: -122.42,
                                               timeZone: "America/Los_Angeles")

    /// The cities known by name, in order.
    public static let cities: [DaylightPlace] = cityLines.split(separator: "\n").compactMap { line in
        let p = line.split(separator: "|")
        guard p.count == 4, let lat = Double(p[1]), let lon = Double(p[2]) else { return nil }
        return DaylightPlace(name: String(p[0]), latitude: lat, longitude: lon, timeZone: String(p[3]))
    }

    private static let cityLines = """
    Abu Dhabi|24.45|54.38|Asia/Dubai
    Accra|5.6|-0.19|Africa/Accra
    Addis Ababa|9.03|38.74|Africa/Addis_Ababa
    Adelaide|-34.93|138.6|Australia/Adelaide
    Albuquerque|35.08|-106.65|America/Denver
    Algiers|36.75|3.06|Africa/Algiers
    Amsterdam|52.37|4.9|Europe/Amsterdam
    Anchorage|61.22|-149.9|America/Anchorage
    Ankara|39.93|32.86|Europe/Istanbul
    Athens|37.98|23.73|Europe/Athens
    Atlanta|33.75|-84.39|America/New_York
    Auckland|-36.85|174.76|Pacific/Auckland
    Austin|30.27|-97.74|America/Chicago
    Baghdad|33.31|44.36|Asia/Baghdad
    Bangkok|13.76|100.5|Asia/Bangkok
    Barcelona|41.39|2.17|Europe/Madrid
    Beijing|39.9|116.41|Asia/Shanghai
    Beirut|33.89|35.5|Asia/Beirut
    Bergen|60.39|5.32|Europe/Oslo
    Berlin|52.52|13.4|Europe/Berlin
    Bogota|4.71|-74.07|America/Bogota
    Boston|42.36|-71.06|America/New_York
    Brisbane|-27.47|153.03|Australia/Brisbane
    Brussels|50.85|4.35|Europe/Brussels
    Bucharest|44.43|26.1|Europe/Bucharest
    Budapest|47.5|19.04|Europe/Budapest
    Buenos Aires|-34.6|-58.38|America/Argentina/Buenos_Aires
    Cairo|30.04|31.24|Africa/Cairo
    Calgary|51.05|-114.07|America/Edmonton
    Cape Town|-33.92|18.42|Africa/Johannesburg
    Caracas|10.48|-66.9|America/Caracas
    Casablanca|33.57|-7.59|Africa/Casablanca
    Chicago|41.88|-87.63|America/Chicago
    Christchurch|-43.53|172.64|Pacific/Auckland
    Copenhagen|55.68|12.57|Europe/Copenhagen
    Dallas|32.78|-96.8|America/Chicago
    Dar es Salaam|-6.79|39.21|Africa/Dar_es_Salaam
    Darwin|-12.46|130.84|Australia/Darwin
    Delhi|28.61|77.21|Asia/Kolkata
    Denver|39.74|-104.99|America/Denver
    Detroit|42.33|-83.05|America/Detroit
    Dhaka|23.81|90.41|Asia/Dhaka
    Doha|25.29|51.53|Asia/Qatar
    Dubai|25.2|55.27|Asia/Dubai
    Dublin|53.35|-6.26|Europe/Dublin
    Edinburgh|55.95|-3.19|Europe/London
    Florence|43.77|11.26|Europe/Rome
    Geneva|46.2|6.14|Europe/Zurich
    Hamburg|53.55|9.99|Europe/Berlin
    Hanoi|21.03|105.85|Asia/Ho_Chi_Minh
    Havana|23.11|-82.37|America/Havana
    Helsinki|60.17|24.94|Europe/Helsinki
    Ho Chi Minh City|10.82|106.63|Asia/Ho_Chi_Minh
    Hobart|-42.88|147.33|Australia/Hobart
    Hong Kong|22.32|114.17|Asia/Hong_Kong
    Honolulu|21.31|-157.86|Pacific/Honolulu
    Houston|29.76|-95.37|America/Chicago
    Istanbul|41.01|28.98|Europe/Istanbul
    Jakarta|-6.21|106.85|Asia/Jakarta
    Jerusalem|31.77|35.21|Asia/Jerusalem
    Johannesburg|-26.2|28.05|Africa/Johannesburg
    Karachi|24.86|67.01|Asia/Karachi
    Kathmandu|27.72|85.32|Asia/Kathmandu
    Kuala Lumpur|3.14|101.69|Asia/Kuala_Lumpur
    Kyiv|50.45|30.52|Europe/Kyiv
    Kyoto|35.01|135.77|Asia/Tokyo
    Lagos|6.52|3.38|Africa/Lagos
    Las Vegas|36.17|-115.14|America/Los_Angeles
    Lima|-12.05|-77.04|America/Lima
    Lisbon|38.72|-9.14|Europe/Lisbon
    London|51.51|-0.13|Europe/London
    Los Angeles|34.05|-118.24|America/Los_Angeles
    Lyon|45.76|4.84|Europe/Paris
    Madrid|40.42|-3.7|Europe/Madrid
    Manchester|53.48|-2.24|Europe/London
    Manila|14.6|120.98|Asia/Manila
    Marrakesh|31.63|-7.98|Africa/Casablanca
    Melbourne|-37.81|144.96|Australia/Melbourne
    Mexico City|19.43|-99.13|America/Mexico_City
    Miami|25.76|-80.19|America/New_York
    Milan|45.46|9.19|Europe/Rome
    Minneapolis|44.98|-93.27|America/Chicago
    Montevideo|-34.9|-56.16|America/Montevideo
    Montreal|45.5|-73.57|America/Toronto
    Moscow|55.76|37.62|Europe/Moscow
    Mumbai|19.08|72.88|Asia/Kolkata
    Munich|48.14|11.58|Europe/Berlin
    Nairobi|-1.29|36.82|Africa/Nairobi
    Nashville|36.16|-86.78|America/Chicago
    New Orleans|29.95|-90.07|America/Chicago
    New York|40.71|-74.01|America/New_York
    Nice|43.7|7.27|Europe/Paris
    Osaka|34.69|135.5|Asia/Tokyo
    Oslo|59.91|10.75|Europe/Oslo
    Palm Springs|33.83|-116.55|America/Los_Angeles
    Panama City|8.98|-79.52|America/Panama
    Paris|48.86|2.35|Europe/Paris
    Perth|-31.95|115.86|Australia/Perth
    Philadelphia|39.95|-75.17|America/New_York
    Phoenix|33.45|-112.07|America/Phoenix
    Portland|45.52|-122.68|America/Los_Angeles
    Porto|41.15|-8.61|Europe/Lisbon
    Prague|50.08|14.44|Europe/Prague
    Quito|-0.18|-78.47|America/Guayaquil
    Reykjavik|64.15|-21.94|Atlantic/Reykjavik
    Riga|56.95|24.11|Europe/Riga
    Rio de Janeiro|-22.91|-43.17|America/Sao_Paulo
    Riyadh|24.71|46.68|Asia/Riyadh
    Rome|41.9|12.5|Europe/Rome
    Salt Lake City|40.76|-111.89|America/Denver
    San Diego|32.72|-117.16|America/Los_Angeles
    San Francisco|37.77|-122.42|America/Los_Angeles
    San Jose|37.34|-121.89|America/Los_Angeles
    San Juan|18.47|-66.11|America/Puerto_Rico
    Santa Fe|35.69|-105.94|America/Denver
    Santiago|-33.45|-70.67|America/Santiago
    Sao Paulo|-23.55|-46.63|America/Sao_Paulo
    Seattle|47.61|-122.33|America/Los_Angeles
    Seoul|37.57|126.98|Asia/Seoul
    Shanghai|31.23|121.47|Asia/Shanghai
    Singapore|1.35|103.82|Asia/Singapore
    Stockholm|59.33|18.07|Europe/Stockholm
    Sydney|-33.87|151.21|Australia/Sydney
    Taipei|25.03|121.57|Asia/Taipei
    Tallinn|59.44|24.75|Europe/Tallinn
    Tehran|35.69|51.39|Asia/Tehran
    Tel Aviv|32.09|34.78|Asia/Jerusalem
    Tokyo|35.68|139.69|Asia/Tokyo
    Toronto|43.65|-79.38|America/Toronto
    Tromso|69.65|18.96|Europe/Oslo
    Tunis|36.81|10.18|Africa/Tunis
    Vancouver|49.28|-123.12|America/Vancouver
    Venice|45.44|12.32|Europe/Rome
    Vienna|48.21|16.37|Europe/Vienna
    Vilnius|54.69|25.28|Europe/Vilnius
    Warsaw|52.23|21.01|Europe/Warsaw
    Washington|38.91|-77.04|America/New_York
    Wellington|-41.29|174.78|Pacific/Auckland
    Zurich|47.38|8.54|Europe/Zurich
    """
}
