// iOS implementations of the engine dependencies that both the app (vault-core) and the AutoFill
// extension use (spec §4.3: one copy of the code, no UIApplication here):
//  - vault files: Application Support/vault, or `<App Group container>/vault` when the build has an
//    App Group (AutoFill builds); NSFileProtectionComplete, excluded from backups
//  - Keychain: ThisDeviceOnly; vk.bio / admin.key behind `.biometryCurrentSet` (Face ID). In
//    AutoFill builds items live in the shared access group so the extension can read them
//  - LocalAuthentication for the biometric prompt (the evaluated LAContext is reused for the read)
//
// The App Group and the Keychain group are derived from the app's bundle identifier in AutoFill
// builds only (see SharedContainer); other builds keep the app-private locations.
#if os(iOS)
  import Foundation
  import LocalAuthentication
  import Security

  public enum SharedContainer {
    /// The extension's bundle identifier is the app's plus this suffix (targets/autofill).
    public static let extensionSuffix = ".autofill"

    /// AutoFill builds set `LVSharedAccess` (app: app.config.ts with LV_IOS_AUTOFILL=1; extension:
    /// its Info.plist) and `LVAppIdentifierPrefix` = `$(AppIdentifierPrefix)` (the team prefix).
    static var sharedAccess: Bool { Bundle.main.object(forInfoDictionaryKey: "LVSharedAccess") as? Bool ?? false }

    static var appIdentifierPrefix: String? {
      guard let v = Bundle.main.object(forInfoDictionaryKey: "LVAppIdentifierPrefix") as? String, !v.isEmpty, !v.contains("$(") else {
        return nil
      }
      return v
    }

    /// The app's bundle identifier, also inside the extension.
    public static var appBundleId: String? {
      guard let id = Bundle.main.bundleIdentifier else { return nil }
      if Bundle.main.bundleURL.pathExtension == "appex", id.hasSuffix(extensionSuffix) {
        return String(id.dropLast(extensionSuffix.count))
      }
      return id
    }

    /// `group.<app bundle id>` (entitlement in app.config.ts and targets/autofill).
    public static var appGroup: String? {
      guard sharedAccess, let id = appBundleId else { return nil }
      return "group." + id
    }

    /// `<team prefix><app bundle id>.shared` (`keychain-access-groups` in both targets).
    public static var keychainGroup: String? {
      guard sharedAccess, let id = appBundleId, let prefix = appIdentifierPrefix else { return nil }
      return prefix + id + ".shared"
    }

    /// Directory of the vault files. With an App Group, files left by an earlier build without
    /// one (Application Support/vault) are moved over once.
    public static func vaultDirectory() throws -> URL {
      let fm = FileManager.default
      let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        .appendingPathComponent("vault", isDirectory: true)
      guard let group = appGroup, let container = fm.containerURL(forSecurityApplicationGroupIdentifier: group) else {
        return support
      }
      let shared = container.appendingPathComponent("vault", isDirectory: true)
      if !fm.fileExists(atPath: shared.path), fm.fileExists(atPath: support.path) {
        try? fm.moveItem(at: support, to: shared)
      }
      return shared
    }
  }

  // MARK: - files

  public final class FileVaultStorage: VaultStorage, @unchecked Sendable {
    public let dir: URL

    public init(directory: URL? = nil) throws {
      var d = try directory ?? SharedContainer.vaultDirectory()
      try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try d.setResourceValues(values)
      dir = d
    }

    func url(_ name: String) -> URL { dir.appendingPathComponent(name, isDirectory: false) }

    public func read(_ name: String) throws -> Bytes? {
      let u = url(name)
      guard FileManager.default.fileExists(atPath: u.path) else { return nil }
      do { return Array(try Data(contentsOf: u)) } catch { throw VaultCoreError(.io, "read failed") }
    }

    public func write(_ name: String, _ data: Bytes) throws {
      do { try Data(data).write(to: url(name), options: [.completeFileProtection]) } catch { throw VaultCoreError(.io, "write failed") }
    }

    /// POSIX rename(2): atomically replaces `to`.
    public func rename(_ from: String, _ to: String) throws {
      guard Darwin.rename(url(from).path, url(to).path) == 0 else { throw VaultCoreError(.io, "rename failed") }
    }

    public func remove(_ name: String) throws {
      let u = url(name)
      if FileManager.default.fileExists(atPath: u.path) {
        do { try FileManager.default.removeItem(at: u) } catch { throw VaultCoreError(.io, "remove failed") }
      }
    }

    public func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }
  }

  // MARK: - Keychain

  public final class KeychainKeystore: Keystore, @unchecked Sendable {
    let service = "localvault.vault"
    /// Shared access group (AutoFill builds). nil: the app's default group.
    let group: String?

    public init(group: String? = SharedContainer.keychainGroup) { self.group = group }

    /// Query for one item in any group this process can see (the app also finds items written
    /// before it had a shared group; the extension only sees the shared one).
    private func base(_ account: String) -> [String: Any] {
      [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    /// Attributes for a new item: pinned to the shared group when there is one.
    private func addBase(_ account: String) -> [String: Any] {
      var q = base(account)
      if let group { q[kSecAttrAccessGroup as String] = group }
      return q
    }

    /// A plain marker next to each gated slot: "the key existed", so a missing gated item after a
    /// biometric enrollment change reads as E_BIOMETRY_INVALIDATED instead of "never set".
    private func marker(_ slot: KeystoreSlot) -> String { slot.rawValue + ".present" }

    private func exists(_ account: String) -> Bool {
      var q = base(account)
      q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
      let s = SecItemCopyMatching(q as CFDictionary, nil)
      return s == errSecSuccess || s == errSecInteractionNotAllowed
    }

    public func read(_ slot: KeystoreSlot, auth: AuthToken?) async throws -> Bytes? {
      var q = base(slot.rawValue)
      q[kSecReturnData as String] = true
      q[kSecReturnAttributes as String] = true
      q[kSecMatchLimit as String] = kSecMatchLimitOne
      if slot.biometricGated {
        guard let ctx = auth?.context as? LAContext else { throw VaultCoreError(.authFailed, "slot needs a biometric prompt") }
        q[kSecUseAuthenticationContext as String] = ctx
      }
      var out: CFTypeRef?
      let status = SecItemCopyMatching(q as CFDictionary, &out)
      switch status {
      case errSecSuccess:
        guard let item = out as? [String: Any], let d = item[kSecValueData as String] as? Data else { return nil }
        let value = Array(d)
        // Written before this build had a shared group: move it there so the extension can read it.
        if let group, (item[kSecAttrAccessGroup as String] as? String) != group {
          try? await write(slot, value)
        }
        return value
      case errSecItemNotFound:
        if slot.biometricGated && exists(marker(slot)) { throw VaultCoreError(.biometryInvalidated) }
        return nil
      case errSecUserCanceled:
        throw VaultCoreError(.authCanceled)
      case errSecAuthFailed:
        throw VaultCoreError(slot.biometricGated ? .biometryInvalidated : .authFailed)
      default:
        throw VaultCoreError(.io, "keychain read failed (\(status))")
      }
    }

    public func write(_ slot: KeystoreSlot, _ value: Bytes) async throws {
      SecItemDelete(base(slot.rawValue) as CFDictionary)
      var q = addBase(slot.rawValue)
      q[kSecValueData as String] = Data(value)
      if slot.biometricGated {
        var err: Unmanaged<CFError>?
        guard let ac = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &err) else {
          throw VaultCoreError(.biometryUnavailable)
        }
        q[kSecAttrAccessControl as String] = ac
      } else {
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      }
      let status = SecItemAdd(q as CFDictionary, nil)
      guard status == errSecSuccess else {
        // No device passcode: biometric-protected items cannot exist.
        if slot.biometricGated { throw VaultCoreError(.biometryUnavailable) }
        throw VaultCoreError(.io, "keychain write failed (\(status))")
      }
      if slot.biometricGated {
        SecItemDelete(base(marker(slot)) as CFDictionary)
        var m = addBase(marker(slot))
        m[kSecValueData as String] = Data([1])
        m[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(m as CFDictionary, nil)
      }
    }

    public func delete(_ slot: KeystoreSlot) async throws {
      SecItemDelete(base(slot.rawValue) as CFDictionary)
      if slot.biometricGated { SecItemDelete(base(marker(slot)) as CFDictionary) }
    }
  }

  // MARK: - Face ID / Touch ID

  public final class LocalAuthBiometric: Biometric, @unchecked Sendable {
    public init() {}

    public func availability() async -> (available: Bool, kind: BiometricKind) {
      let ctx = LAContext()
      var err: NSError?
      let ok = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
      let kind: BiometricKind
      switch ctx.biometryType {
      case .faceID: kind = .faceId
      case .touchID: kind = .touchId
      case .none: kind = .none
      default: kind = .biometric
      }
      return (ok, ok ? kind : .none)
    }

    public func authenticate(reason: String) async throws -> AuthToken {
      let ctx = LAContext()
      ctx.localizedFallbackTitle = ""  // no passcode fallback: the gated keys need biometry
      var err: NSError?
      guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else {
        throw VaultCoreError(.biometryUnavailable)
      }
      do {
        _ = try await ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
        return AuthToken(context: ctx)
      } catch let e as LAError {
        switch e.code {
        case .userCancel, .appCancel, .systemCancel, .userFallback: throw VaultCoreError(.authCanceled)
        case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet: throw VaultCoreError(.biometryUnavailable)
        default: throw VaultCoreError(.authFailed)
        }
      } catch {
        throw VaultCoreError(.authFailed)
      }
    }
  }
#endif
