import AniAPI
import AniCore
import Foundation
import GRDB

/// SQLite schema version aligned with Animeko's relational data model.
public enum AniDatabaseSchema {
    public static let version = 30

    public static func makeInMemoryQueue() throws -> DatabaseQueue {
        try DatabaseQueue()
    }
}
