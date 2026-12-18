// iOS implementations of the VaultKit dependencies that only the app uses (spec §5 storage table).
// Files, Keychain and Face ID live in VaultKit (Platform/AppleAdapters.swift) so the AutoFill
// extension shares them (§4.3).
//  - UIPasteboard: local only, with an expiration date
//  - export / import files
import Foundation
import UIKit
import UniformTypeIdentifiers
import VaultKit

// MARK: - clipboard

final class PasteboardClipboard: SecureClipboard, @unchecked Sendable {
  func setSensitive(_ text: String, ttlSec: Int?) async throws {
    await MainActor.run {
      var options: [UIPasteboard.OptionsKey: Any] = [.localOnly: true]
      if let ttlSec { options[.expirationDate] = Date().addingTimeInterval(Double(ttlSec)) }
      UIPasteboard.general.setItems([[UTType.plainText.identifier: text]], options: options)
    }
  }
}

// MARK: - export / import files

final class AppFiles: FileAccess, @unchecked Sendable {
  func write(suggestedName: String, data: Bytes) async throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("exports", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let u = dir.appendingPathComponent(suggestedName)
    do { try Data(data).write(to: u, options: [.completeFileProtection]) } catch { throw VaultCoreError(.io, "export write failed") }
    return u.absoluteString
  }

  func read(uri: String) async throws -> Bytes {
    guard let u = URL(string: uri) else { throw VaultCoreError(.notFound) }
    let scoped = u.startAccessingSecurityScopedResource()
    defer { if scoped { u.stopAccessingSecurityScopedResource() } }
    do { return Array(try Data(contentsOf: u)) } catch { throw VaultCoreError(.importFormat, "file cannot be read") }
  }

  func delete(uri: String) async throws {
    guard let u = URL(string: uri) else { return }
    try? FileManager.default.removeItem(at: u)
  }
}
