import Foundation

enum PathCatalogLoader {
    enum LoadError: Error, Equatable {
        case missingResource
        case malformedJSON
    }

    static func load(_ bundle: Bundle = .main) throws -> PathCatalog {
        guard let url = bundle.url(forResource: "Paths", withExtension: "json") else {
            throw LoadError.missingResource
        }
        return try decode(try Data(contentsOf: url))
    }

    static func decode(_ data: Data) throws -> PathCatalog {
        let catalog: PathCatalog
        do {
            catalog = try JSONDecoder().decode(PathCatalog.self, from: data)
        } catch {
            throw LoadError.malformedJSON
        }
        return try catalog.validated()
    }
}