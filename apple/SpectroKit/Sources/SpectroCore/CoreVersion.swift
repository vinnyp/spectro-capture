/// The version of the Rust library loaded by this process.
public enum CoreVersion {
    public static var current: String { coreVersion() }
}
