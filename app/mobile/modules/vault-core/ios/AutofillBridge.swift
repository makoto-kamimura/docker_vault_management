// The app's half of iOS AutoFill (spec §10.4, §10.6): keeps `ASCredentialIdentityStore` in step
// with the vault and answers getAutofillStatus / requestEnableAutofill. The extension itself lives
// in targets/autofill and is only built with LV_IOS_AUTOFILL=1 (it needs a paid Apple developer
// team); without it, everything here reports "unsupported" and does nothing.
import AuthenticationServices
import Foundation
import VaultKit

enum AutofillBridge {
  static let extensionPoint = "com.apple.authentication-services-credential-provider-ui"

  /// True when this build embeds the credential provider extension.
  static let extensionBundled: Bool = {
    guard let dir = Bundle.main.builtInPlugInsURL,
      let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
    else { return false }
    return items.contains { u in
      guard u.pathExtension == "appex", let ext = Bundle(url: u)?.object(forInfoDictionaryKey: "NSExtension") as? [String: Any] else {
        return false
      }
      return ext["NSExtensionPointIdentifier"] as? String == extensionPoint
    }
  }()

  static func isEnabled() async -> Bool {
    guard extensionBundled else { return false }
    return await ASCredentialIdentityStore.shared.state().isEnabled
  }

  static func status() async -> JSONValue {
    let supported = extensionBundled
    let enabled = await isEnabled()
    var textInsertion = false
    if #available(iOS 18.0, *) { textInsertion = supported }
    return .obj([("supported", .bool(supported)), ("enabled", .bool(enabled)), ("textInsertionSupported", .bool(textInsertion))])
  }

  /// §10.6: iOS 18 asks in place; iOS 17 opens the Settings page (the app shows the steps).
  static func requestEnable() async -> Bool {
    guard extensionBundled else { return false }
    if #available(iOS 18.0, *) {
      return await ASSettingsHelper.requestToTurnOnCredentialProviderExtension()
    }
    try? await ASSettingsHelper.openCredentialProviderAppSettings()
    return await isEnabled()
  }

  /// §10.4: full replacement, only while the vault is unlocked (a locked vault keeps the last
  /// list). With "show usernames before authentication" off, the store is emptied.
  static func sync(_ engine: VaultEngine) async {
    guard await isEnabled() else { return }
    let store = ASCredentialIdentityStore.shared
    guard await engine.showsUsernamesBeforeAuth() else {
      try? await store.removeAllCredentialIdentities()
      return
    }
    guard let ids = try? await engine.autofillIdentities() else { return }
    let list: [any ASCredentialIdentity] = ids.map { i in
      let c = ASPasswordCredentialIdentity(
        serviceIdentifier: ASCredentialServiceIdentifier(identifier: i.serviceIdentifier, type: .domain), user: i.user,
        recordIdentifier: i.recordIdentifier)
      c.rank = i.rank
      return c
    }
    try? await store.replaceCredentialIdentities(list)
  }

  /// The account left this device (wipe, revoke): nothing may stay in QuickType.
  static func clear() async {
    guard extensionBundled else { return }
    try? await ASCredentialIdentityStore.shared.removeAllCredentialIdentities()
  }
}
