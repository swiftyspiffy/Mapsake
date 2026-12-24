//
//  SunPosition.swift
//  Mapsake
//
//  Approximate subsolar point (the lat/lon on Earth where the sun is directly
//  overhead) for the current time, so the globe's day/night terminator lines up
//  with reality. Good to ~1°, which is plenty for a stylized globe.
//

import Foundation

enum SunPosition {
    /// Subsolar point in degrees (lat −90…90, lon −180…180) for the given instant (UTC-based).
    static func subsolar(at date: Date) -> (lat: Double, lon: Double) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let dayOfYear = Double(cal.ordinality(of: .day, in: .year, for: date) ?? 1)

        // Fractional UTC hour of day (timeIntervalSince1970 is anchored to UTC midnight).
        let utcHours = (date.timeIntervalSince1970 / 3600).truncatingRemainder(dividingBy: 24)

        // Solar declination (Cooper's approximation), degrees.
        let declination = -23.44 * cos((360.0 / 365.0) * (dayOfYear + 10) * .pi / 180)

        // Sun is over the Greenwich meridian (~lon 0) at 12:00 UTC, moving west 15°/hr.
        var lon = -15.0 * (utcHours - 12.0)
        while lon < -180 { lon += 360 }
        while lon > 180 { lon -= 360 }

        return (declination, lon)
    }

    /// Solar elevation in degrees at an arbitrary point and instant (positive = sun above the
    /// horizon). Same ~1° approximation as `subsolar`, which is plenty for classifying a photo's
    /// light (day / golden hour / blue hour / night) from its GPS coordinate + timestamp.
    static func elevation(lat: Double, lon: Double, at date: Date) -> Double {
        let sub = subsolar(at: date)
        let phi = lat * .pi / 180
        let delta = sub.lat * .pi / 180
        // Hour angle: how far (in longitude) the observer is from the subsolar meridian.
        var hourAngle = (lon - sub.lon) * .pi / 180
        while hourAngle < -.pi { hourAngle += 2 * .pi }
        while hourAngle > .pi { hourAngle -= 2 * .pi }
        let sinElev = sin(phi) * sin(delta) + cos(phi) * cos(delta) * cos(hourAngle)
        return asin(max(-1, min(1, sinElev))) * 180 / .pi
    }
}
