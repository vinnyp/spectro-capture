/// Calling the marker keeps test-controls visible even after dead stripping.
public enum TestHostBoundary {
    public static func verify() {
        GeneratedCoreVariant.verify()
    }
}
