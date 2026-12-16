import Foundation

struct WallpaperSunPosition {
    let altitude: Double
    let azimuth: Double

    // Solar HEICs can describe an idealized east-to-west arc. Actual sunset
    // azimuth varies by season and latitude, even at the same light level.
    // Use direction to distinguish dawn from dusk, then match elevation.
    func matchRank(for other: Self) -> (Int, Double, Double) {
        let sameHalf = (azimuth < 180) == (other.azimuth < 180)
        let bearing = abs(azimuth - other.azimuth).truncatingRemainder(dividingBy: 360)
        return (sameHalf ? 0 : 1, abs(altitude - other.altitude), min(bearing, 360 - bearing))
    }

    static func position(at date: Date, in timeZone: TimeZone = .current) -> Self? {
        guard let place = locations[timeZone.identifier] else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let day = calendar.ordinality(of: .day, in: .year, for: date),
              let daysInYear = calendar.range(of: .day, in: .year, for: date)?.count else { return nil }
        let local = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hour = Double(local.hour ?? 0) + Double(local.minute ?? 0) / 60 + Double(local.second ?? 0) / 3600

        // NOAA fractional-year solar equations, using the configured time zone's reference city.
        let radians = Double.pi / 180
        let year = 2 * Double.pi / Double(daysInYear) * (Double(day - 1) + (hour - 12) / 24)
        let equation = 229.18 * (0.000075 + 0.001868 * cos(year) - 0.032077 * sin(year)
                                - 0.014615 * cos(2 * year) - 0.040849 * sin(2 * year))
        let declination = 0.006918 - 0.399912 * cos(year) + 0.070257 * sin(year)
            - 0.006758 * cos(2 * year) + 0.000907 * sin(2 * year)
            - 0.002697 * cos(3 * year) + 0.00148 * sin(3 * year)
        let minutes = hour * 60 + equation + 4 * place.longitude - Double(timeZone.secondsFromGMT(for: date)) / 60
        let angle = (minutes / 4 - 180) * radians
        let lat = place.latitude * radians
        let altitude = asin(sin(lat) * sin(declination) + cos(lat) * cos(declination) * cos(angle)) / radians
        let azimuth = atan2(sin(angle), cos(angle) * sin(lat) - tan(declination) * cos(lat)) / radians + 180
        return Self(altitude: altitude, azimuth: azimuth)
    }

    private static let locations: [String: (latitude: Double, longitude: Double)] = {
        guard let text = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) else { return [:] }
        var result: [String: (Double, Double)] = [:]
        for line in text.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let fields = line.split(separator: "\t")
            guard fields.count >= 3 else { continue }
            let coordinates = fields[1]
            guard let split = coordinates.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }),
                  let latitude = degrees(coordinates[..<split], digits: 2),
                  let longitude = degrees(coordinates[split...], digits: 3) else { continue }
            result[String(fields[2])] = (latitude, longitude)
        }
        return result
    }()

    private static func degrees(_ text: Substring, digits: Int) -> Double? {
        let magnitude = text.dropFirst()
        guard magnitude.count == digits + 2 || magnitude.count == digits + 4,
              let degrees = Double(magnitude.prefix(digits)),
              let minutes = Double(magnitude.dropFirst(digits).prefix(2)) else { return nil }
        let seconds = Double(magnitude.dropFirst(digits + 2)) ?? 0
        return (text.hasPrefix("-") ? -1 : 1) * (degrees + minutes / 60 + seconds / 3600)
    }
}
