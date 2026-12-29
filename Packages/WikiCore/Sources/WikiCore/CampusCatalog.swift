import Foundation
import WikiContract

/// Loaded identically by the app and the portable integration tests.
public struct CampusCatalog: Sendable {
    public let native: CampusNativeBundle
    public let manifest: CurriculumManifest
    public let guides: GuideBundle
    public let majors: MajorsBundle
    public let coder: CoderBundle
    public let search: CampusSearchEngine

    public init(directory: URL) throws {
        func read<T: Decodable>(_ name: String) throws -> T {
            let data = try Data(contentsOf: directory.appendingPathComponent("\(name).json"))
            return try JSONDecoder().decode(T.self, from: data)
        }
        native = try read("native-index")
        manifest = try read("curricula-manifest")
        guides = try read("guides")
        majors = try read("majors")
        coder = try read("coder")
        search = CampusSearchEngine(native: native, guides: guides, majors: majors, coder: coder)
    }
}
