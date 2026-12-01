import Foundation

/// Plain-language limits shown in About. These are not measured claims.
public enum KnownLimitations {
    public static let items: [String] = [
        "Pack temperature comes from group 4 (the third byte of each 3-byte slot, as a signed °C value) and is unverified on a ZE1.",
        "The power sign (powerKw = voltage × current, where current is a signed 32-bit value divided by 1024; positive means accelerating and negative means regen or charging) is unverified.",
        "The approximate dash SoC, (SoC − 5) / 0.92, is a heuristic with no ZE1 source.",
        "GIDs, usable kWh, range, and QC and L1–L2 counts are blank.",
        "TPMS and VCM (odometer, ambient, speed, and gear) decodes are unverified.",
        "12 V is log-only.",
        "STmin 0 may overrun slow clones.",
        "Trips carry no energy on a ZE1 (SoC a → b only).",
        "The DTC read covers the battery computer only.",
        "Nothing has been validated on hardware yet."
    ]
}
