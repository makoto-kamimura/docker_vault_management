// iOS AutoFill (spec §9.3, §10.2, §10.4): Identity Store entries, the extension's list, the
// credential handed to the OS, and the extension's read-only use of the app's files.
import XCTest

@testable import VaultKit

final class EngineAutofillTests: XCTestCase {
  private func login(_ title: String, user: String, urls: [(String, String)]) -> ItemInput {
    ItemInput(title: title, username: user, password: "\(title)-pass", urls: urls.map { UrlEntry(url: $0.0, match: $0.1) }, notes: "", favorite: false)
  }

  func testIdentitiesPerServiceAndSetting() async throws {
    let s = FakeServer()
    let p = Phone()
    try await setup(s, p)
    let gh = try await p.e.saveItem(login("GitHub", user: "octo", urls: [
      ("https://github.com/login", "domain"), ("https://gist.github.com", "domain"), ("https://api.github.com", "host"),
    ]))
    let ghId = gh["id"]!.s!
    let bank = try await p.e.saveItem(login("Bank", user: "", urls: [("https://www.bank.co.jp", "host"), ("10.0.0.1", "domain")]))
    let bankId = bank["id"]!.s!
    let old = try await p.e.saveItem(login("Old", user: "old", urls: [("https://old.example", "domain")]))
    try await p.e.trashItem(old["id"]!.s!)
    _ = try await p.e.copy(ghId, field: "password")

    let ids = try await p.e.autofillIdentities()
    // Domain matches register the registrable domain once; host matches the host; IPs as they are.
    XCTAssertEqual(ids.map(\.serviceIdentifier), ["github.com", "api.github.com", "www.bank.co.jp", "10.0.0.1"])
    XCTAssertEqual(ids.map(\.recordIdentifier), [ghId, ghId, bankId, bankId])
    // An empty username falls back to the title; rank is the use count.
    XCTAssertEqual(ids.map(\.user), ["octo", "octo", "Bank", "Bank"])
    XCTAssertEqual(ids.map(\.rank), [1, 1, 0, 0])

    // FR-46: off means nothing is registered before authentication.
    try await p.e.updateSettings(.obj([("showUsernameBeforeAuth", .bool(false))]))
    await aEq(await p.e.showsUsernamesBeforeAuth(), false)
    await aEq(try await p.e.autofillIdentities().count, 0)

    await p.e.lock()
    await assertThrowsCode(.locked) { try await p.e.autofillIdentities() }
  }

  func testItemsMatchedFirstAndCredentialRecordsUse() async throws {
    let s = FakeServer()
    let p = Phone()
    try await setup(s, p)
    let a = try await p.e.saveItem(login("Zeta", user: "z", urls: [("https://shop.example.com", "domain")]))
    let b = try await p.e.saveItem(login("alpha", user: "a", urls: [("https://www.example.com", "host")]))
    let c = try await p.e.saveItem(login("Mid", user: "m", urls: [("https://other.test", "domain")]))

    // A domain identifier: the exact host first, then the registrable-domain match; others by title.
    let r = try await p.e.autofillItems(serviceIdentifiers: ["www.example.com"])
    XCTAssertEqual(r.matched.map(\.id), [b["id"]!.s!, a["id"]!.s!])
    XCTAssertEqual(r.others.map(\.title), ["Mid"])
    XCTAssertEqual(r.matched.first?.hosts, ["www.example.com"])
    // URL identifiers work too; nothing matches http or an empty list.
    await aEq(try await p.e.autofillItems(serviceIdentifiers: ["https://other.test/login"]).matched.map(\.id), [c["id"]!.s!])
    await aEq(try await p.e.autofillItems(serviceIdentifiers: ["http://www.example.com"]).matched.count, 0)
    let none = try await p.e.autofillItems(serviceIdentifiers: [])
    XCTAssertEqual(none.matched.count, 0)
    XCTAssertEqual(none.others.map(\.title), ["alpha", "Mid", "Zeta"])

    let cred = try await p.e.autofillCredential(a["id"]!.s!)
    XCTAssertEqual(cred.user, "z")
    XCTAssertEqual(cred.password, "Zeta-pass")
    await aNotNil(try await p.e.getItem(a["id"]!.s!)["lastUsedAt"]?.s)
    XCTAssertTrue(p.storage.exists("usage.lv"))

    try await p.e.trashItem(a["id"]!.s!)
    await assertThrowsCode(.notFound) { try await p.e.autofillCredential(a["id"]!.s!) }
    await assertThrowsCode(.notFound) { try await p.e.autofillCredential("missing") }
  }

  /// The extension opens the app's files with its own engine: it can unlock and fill, records the
  /// use, and never rewrites the vault or the device settings.
  func testExtensionEngineIsReadOnlyExceptUsage() async throws {
    let s = FakeServer()
    let p = Phone()
    try await setup(s, p)
    let gh = try await p.e.saveItem(login("GitHub", user: "octo", urls: [("https://github.com", "domain")]))
    let id = gh["id"]!.s!
    let old = try await p.e.saveItem(login("Old", user: "o", urls: []))
    try await p.e.trashItem(old["id"]!.s!)
    let vaultBefore = try p.storage.read("vault.lv")
    let localBefore = try p.storage.read("local.json")

    let ext = VaultEngine(EngineDeps(
      storage: ExtensionVaultStorage(p.storage), keystore: p.keystore, biometric: p.bio, clipboard: MemoryClipboard(),
      files: MemoryFiles(), clock: p.clock, platform: "ios"))
    await aEq(await ext.getLockState(), "locked")
    await assertThrowsCode(.wrongPassword) { try await ext.unlockWithPassword("nope") }
    try await ext.unlockWithPassword(PW)
    let cred = try await ext.autofillCredential(id)
    XCTAssertEqual(cred.password, "GitHub-pass")

    // 31 days later the extension's engine purges the trash in memory only.
    p.clock.advance(31 * 86_400)
    await ext.lock()
    try await ext.unlockWithPassword(PW)

    XCTAssertEqual(try p.storage.read("vault.lv"), vaultBefore)
    XCTAssertEqual(try p.storage.read("local.json"), localBefore)
    XCTAssertTrue(p.storage.exists("usage.lv"))
    // The app sees the use the extension recorded after its next unlock.
    p.restart()
    try await p.e.unlockWithPassword(PW)
    await aNotNil(try await p.e.getItem(id)["lastUsedAt"]?.s)
  }
}
