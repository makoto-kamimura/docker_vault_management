// Storage for the AutoFill extension (spec §10.2 "拡張は通信しない"): reads everything, but only the
// usage history may be written. The app owns `vault.lv` / `local.json`; an extension that saved
// them from its short-lived copy could undo a change the app made meanwhile. Other writes are
// dropped silently so engine paths that persist as a side effect (trash purge, .bak recovery)
// still work in memory.

public final class ExtensionVaultStorage: VaultStorage, @unchecked Sendable {
  let inner: VaultStorage
  static let writable: Set<String> = ["usage.lv", "usage.lv.tmp", "usage.lv.bak"]

  public init(_ inner: VaultStorage) { self.inner = inner }

  public func read(_ name: String) throws -> Bytes? { try inner.read(name) }
  public func exists(_ name: String) -> Bool { inner.exists(name) }

  public func write(_ name: String, _ data: Bytes) throws {
    if Self.writable.contains(name) { try inner.write(name, data) }
  }

  public func rename(_ from: String, _ to: String) throws {
    if Self.writable.contains(from) && Self.writable.contains(to) { try inner.rename(from, to) }
  }

  public func remove(_ name: String) throws {
    if Self.writable.contains(name) { try inner.remove(name) }
  }
}
