// The list of every module's schema, and operations that span modules.
import GRDB
@_exported import Launchers
@_exported import Navigation
@_exported import Platform
@_exported import Tokens
@_exported import WidgetShared

/// Every module's table-creating function, in the order `Storage` runs them. Records adds the first.
public let moduleSchemas: [@Sendable (Database) throws -> Void] = []
