// The extension's view of the vault (spec §10.2, §10.7): its own VaultEngine on the files and
// Keychain items the app shares through the App Group. It does not talk to the server, never
// writes the vault itself (ExtensionVaultStorage), and is locked every time it starts: the app's
// unlocked state is not shared.
import Foundation
import VaultKit

/// The extension never copies to the clipboard or touches export files.
private struct NoClipboard: SecureClipboard {
  func setSensitive(_ text: String, ttlSec: Int?) async throws {}
}

private struct NoFiles: FileAccess {
  func write(suggestedName: String, data: Bytes) async throws -> String { throw VaultCoreError(.invalidInput, "not available in the extension") }
  func read(uri: String) async throws -> Bytes { throw VaultCoreError(.invalidInput, "not available in the extension") }
  func delete(uri: String) async throws {}
}

@MainActor
final class ExtensionVault: ObservableObject {
  enum Phase: Equatable {
    case loading
    /// No account on this device (or the files cannot be read): use the app first.
    case unavailable
    case locked
    case unlocked
  }

  @Published private(set) var phase: Phase = .loading
  @Published private(set) var biometricsEnabled = false
  @Published private(set) var busy = false
  @Published var message: String?

  private let engine: VaultEngine?

  init() {
    if let storage = try? FileVaultStorage() {
      engine = VaultEngine(EngineDeps(
        storage: ExtensionVaultStorage(storage), keystore: KeychainKeystore(), biometric: LocalAuthBiometric(),
        clipboard: NoClipboard(), files: NoFiles(), platform: "ios"))
    } else {
      engine = nil
    }
  }

  func load() async {
    guard let engine else { phase = .unavailable; return }
    switch await engine.getLockState() {
    case "unlocked": phase = .unlocked
    case "locked":
      biometricsEnabled = (try? await engine.getSettings())?["biometricsEnabled"]?.boolValue ?? false
      phase = .locked
    default: phase = .unavailable
    }
  }

  func unlockWithBiometrics() async {
    await unlock { try await $0.unlockWithBiometrics() }
  }

  func unlockWithPassword(_ password: String) async {
    await unlock { try await $0.unlockWithPassword(password) }
  }

  private func unlock(_ op: (VaultEngine) async throws -> Void) async {
    guard let engine, !busy else { return }
    busy = true
    message = nil
    defer { busy = false }
    do {
      try await op(engine)
      phase = .unlocked
    } catch let e as VaultCoreError {
      message = Self.text(e)
      if e.code == .biometryInvalidated { biometricsEnabled = false }
    } catch {
      message = "ロックを解除できませんでした"
    }
  }

  func items(for serviceIdentifiers: [String]) async -> (matched: [AutofillItem], others: [AutofillItem]) {
    guard let engine else { return ([], []) }
    return (try? await engine.autofillItems(serviceIdentifiers: serviceIdentifiers)) ?? ([], [])
  }

  /// nil when the item is gone (trashed or deleted since the app registered it).
  func credential(_ id: String) async -> (user: String, password: String)? {
    try? await engine?.autofillCredential(id)
  }

  static func text(_ e: VaultCoreError) -> String? {
    switch e.code {
    case .authCanceled: return nil
    case .wrongPassword:
      if let n = e.details?.attemptsLeft { return "マスターパスワードが違います（あと \(n) 回）" }
      return "マスターパスワードが違います"
    case .throttled:
      return "試行回数が上限に達しました。\(e.details?.retryAfterSec ?? 0) 秒後にもう一度お試しください"
    case .biometryInvalidated: return "生体認証の登録が変わりました。マスターパスワードで解除してください"
    case .biometryUnavailable: return "生体認証を使えません。マスターパスワードで解除してください"
    case .corrupted: return "保管庫を読めません。うちカギのアプリを開いてください"
    default: return "ロックを解除できませんでした"
    }
  }
}
