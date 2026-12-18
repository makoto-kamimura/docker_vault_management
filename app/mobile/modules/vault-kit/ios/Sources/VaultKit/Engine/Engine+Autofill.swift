// iOS AutoFill (spec §9.3, §10): the pieces the credential provider extension and the app's
// Identity Store sync need. Platform-neutral: AuthenticationServices stays in the app module and
// the extension; here we only decide which items, users and service identifiers to hand over.
import Foundation

/// One entry for `ASCredentialIdentityStore` (§10.4): a login × one of its URLs.
public struct AutofillIdentity: Sendable, Equatable {
  /// Domain-type service identifier: the registrable domain when the URL matches by domain,
  /// otherwise the host.
  public var serviceIdentifier: String
  /// Username, or the title when the username is empty.
  public var user: String
  public var recordIdentifier: String
  /// Use count (higher first in QuickType).
  public var rank: Int
}

/// A row of the extension's list (§10.5 ItemListView). Title and username only.
public struct AutofillItem: Sendable, Equatable {
  public var id: String
  public var title: String
  public var username: String
  public var hosts: [String]
}

extension VaultEngine {
  /// §10.4: every login that is not in the trash, once per distinct service identifier.
  /// Empty when "show usernames before authentication" is off (FR-46).
  public func autofillIdentities() throws -> [AutofillIdentity] {
    let s = try sess()
    guard local?.showUsernameBeforeAuth ?? true else { return [] }
    var out: [AutofillIdentity] = []
    for (id, p) in s.plains.entries {
      guard let l = p.login, l.trashedAt == nil else { continue }
      var seen = Set<String>()
      for u in l.urls {
        guard let host = Matcher.hostOfStoredUrl(u.url) else { continue }
        let service = (u.match == "domain" && !Matcher.isIpHost(host)) ? (d.psl.registrableDomain(host) ?? host) : host
        guard seen.insert(service).inserted else { continue }
        out.append(AutofillIdentity(
          serviceIdentifier: service, user: l.username.isEmpty ? l.title : l.username, recordIdentifier: id,
          rank: s.usage[id]?.count ?? 0))
      }
    }
    return out
  }

  /// Whether QuickType may list usernames before authentication (FR-46).
  public func showsUsernamesBeforeAuth() -> Bool {
    ensureLoaded()
    return local?.showUsernameBeforeAuth ?? true
  }

  /// §9.3 / §10.5: items matching any of the OS service identifiers (domains or URLs) first, in
  /// matcher order, then everything else. An empty `serviceIdentifiers` matches nothing.
  public func autofillItems(serviceIdentifiers: [String]) throws -> (matched: [AutofillItem], others: [AutofillItem]) {
    let s = try sess()
    var all: [AutofillItem] = []
    var entries: [MatchEntry] = []
    for (id, p) in s.plains.entries {
      guard let l = p.login, l.trashedAt == nil else { continue }
      var hosts: [String] = []
      for u in l.urls { if let h = Matcher.hostOfStoredUrl(u.url), !hosts.contains(h) { hosts.append(h) } }
      all.append(AutofillItem(id: id, title: l.title, username: l.username, hosts: hosts))
      entries.append(MatchEntry(id: id, urls: l.urls, lastUsedAt: s.usage[id]?.lastUsedAt))
    }
    var matchedIds: [String] = []
    for sid in serviceIdentifiers {
      let t = sid.trimmingCharacters(in: .whitespaces)
      guard !t.isEmpty else { continue }
      // `.domain` identifiers carry a bare host; `.URL` ones a full URL.
      let url = t.contains("://") ? t : "https://" + t
      for c in Matcher.match(d.psl, requestUrl: url, entries: entries) where !matchedIds.contains(c.id) {
        matchedIds.append(c.id)
      }
    }
    let byId = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    let matched = matchedIds.compactMap { byId[$0] }
    let others = all.filter { !matchedIds.contains($0.id) }
      .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    return (matched, others)
  }

  /// §10.2: the credential to hand to the OS. Records the use (usage history, §10.2 "入力が完了
  /// したら使用履歴を更新する"). Throws E_NOT_FOUND for a trashed or unknown record, which the
  /// extension reports as `.credentialIdentityNotFound`.
  public func autofillCredential(_ id: String) throws -> (user: String, password: String) {
    let s = try sess()
    guard let l = s.plains[id]?.login, l.trashedAt == nil else { throw VaultCoreError(.notFound, "no such item") }
    let u = session!.usage[id]
    session!.usage[id] = (nowIso, (u?.count ?? 0) + 1)
    try? saveUsage()
    return (l.username, l.password)
  }
}
