import SpectroUI

// Developer wording and invented swatches. Never compiled into the Release app.
enum SampleList {
    static let marker = "spectro_sample_list_marker"
    static let name = "Practice drawer (developer)"
    static let swatches = [
        ("SC-001", "River mist"), ("SC-002", "Clay ember"),
        ("SC-003", "Orchard shade"), ("SC-004", "Paper moon"),
        ("SC-005", "Copper rain"), ("SC-006", "Winter reed"),
        ("SC-007", "Quiet bay"), ("SC-008", "Plum lantern"),
        ("SC-009", "Ochre cloud"), ("SC-010", "Moss ribbon"),
        ("SC-011", "Dawn stone"), ("SC-012", "Evening shell"),
    ]
    @MainActor static func load(into model: CaptureModel, short: Bool = false) {
        model.createCollection(name: name,
            rows: swatches.prefix(short ? 3 : 12).map { .init(code: $0.0, name: $0.1, alternateCode: nil, alternateName: nil) })
    }
}
