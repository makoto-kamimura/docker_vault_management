// Spec §10.5: the extension's screens (SwiftUI). AuthView → ItemListView → (text insertion only)
// TextInsertView. Only titles and usernames are shown; a password leaves the vault only in the
// credential handed to the OS.
import SwiftUI
import VaultKit

/// What the OS asked for (§10.2).
enum AutofillRequest {
  /// Key icon / "Passwords" menu: list, matching items first.
  case list(serviceIdentifiers: [String])
  /// QuickType suggestion tapped: the record the app registered in the Identity Store.
  case record(id: String)
  /// iOS 18 text insertion: pick an item, then its username or password.
  case textToInsert
}

struct ExtensionActions {
  var cancel: () -> Void
  var provide: (_ user: String, _ password: String) -> Void
  var insertText: (_ text: String) -> Void
  var notFound: () -> Void
}

private let indigo = Color(red: 0x1F / 255, green: 0x4A / 255, blue: 0x86 / 255)

struct RootView: View {
  @StateObject var vault = ExtensionVault()
  let request: AutofillRequest
  let actions: ExtensionActions

  var body: some View {
    NavigationStack {
      content
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("キャンセル", action: actions.cancel) }
        }
    }
    .tint(indigo)
    .task { await vault.load() }
  }

  @ViewBuilder private var content: some View {
    switch vault.phase {
    case .loading:
      ProgressView()
    case .unavailable:
      ContentUnavailableView(
        "うちカギを使えません", systemImage: "lock.slash",
        description: Text("うちカギのアプリでアカウントを作成するか、復元してから、もう一度お試しください。"))
    case .locked:
      AuthView(vault: vault)
    case .unlocked:
      switch request {
      case let .record(id):
        ProgressView().task {
          if let c = await vault.credential(id) { actions.provide(c.user, c.password) } else { actions.notFound() }
        }
      case let .list(ids):
        ItemListView(vault: vault, serviceIdentifiers: ids) { item in
          Task {
            if let c = await vault.credential(item.id) { actions.provide(c.user, c.password) } else { actions.notFound() }
          }
        }
      case .textToInsert:
        ItemListView(vault: vault, serviceIdentifiers: []) { _ in } destination: { item in
          TextInsertView(vault: vault, item: item, insert: actions.insertText)
        }
      }
    }
  }
}

// MARK: - AuthView

struct AuthView: View {
  @ObservedObject var vault: ExtensionVault
  @State private var password = ""
  @State private var showPassword = false
  @FocusState private var focused: Bool

  var body: some View {
    VStack(spacing: 20) {
      Image(systemName: "key.horizontal.fill")
        .font(.system(size: 44))
        .foregroundStyle(indigo)
        .padding(.top, 32)
      Text("うちカギ").font(.title2.bold())
      if vault.biometricsEnabled && !showPassword {
        Button {
          Task { await biometrics() }
        } label: {
          Label("Face ID でロックを解除", systemImage: "faceid").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        Button("マスターパスワードを使う") { showPassword = true }
      } else {
        SecureField("マスターパスワード", text: $password)
          .textContentType(.password)
          .textFieldStyle(.roundedBorder)
          .submitLabel(.go)
          .focused($focused)
          .onSubmit { submit() }
        Button(action: submit) {
          Group {
            if vault.busy { ProgressView() } else { Text("ロックを解除") }
          }
          .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(password.isEmpty || vault.busy)
      }
      if let m = vault.message {
        Text(m).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
      }
      Spacer()
    }
    .padding(.horizontal, 24)
    .task {
      // §10.5: the biometric prompt starts as soon as the screen appears.
      if vault.biometricsEnabled { await biometrics() } else { focused = true }
    }
  }

  private func biometrics() async {
    await vault.unlockWithBiometrics()
    if vault.phase == .locked && vault.message != nil {
      showPassword = true
      focused = true
    }
  }

  private func submit() {
    guard !password.isEmpty else { return }
    let p = password
    Task {
      await vault.unlockWithPassword(p)
      if vault.phase == .unlocked { password = "" }
    }
  }
}

// MARK: - ItemListView

struct ItemListView<Destination: View>: View {
  @ObservedObject var vault: ExtensionVault
  let serviceIdentifiers: [String]
  let select: (AutofillItem) -> Void
  let destination: ((AutofillItem) -> Destination)?
  @State private var matched: [AutofillItem] = []
  @State private var others: [AutofillItem] = []
  @State private var query = ""

  init(
    vault: ExtensionVault, serviceIdentifiers: [String], select: @escaping (AutofillItem) -> Void,
    destination: ((AutofillItem) -> Destination)? = nil
  ) {
    self.vault = vault; self.serviceIdentifiers = serviceIdentifiers; self.select = select; self.destination = destination
  }

  var body: some View {
    List {
      let m = filter(matched)
      if !m.isEmpty {
        Section("このサイト") { ForEach(m, id: \.id, content: row) }
      }
      Section("すべて") {
        let o = filter(others)
        if o.isEmpty && m.isEmpty {
          Text(query.isEmpty ? "項目がありません" : "見つかりません").foregroundStyle(.secondary)
        }
        ForEach(o, id: \.id, content: row)
      }
    }
    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "検索")
    .navigationTitle("うちカギ")
    .navigationBarTitleDisplayMode(.inline)
    .task {
      let r = await vault.items(for: serviceIdentifiers)
      matched = r.matched
      others = r.others
    }
  }

  @ViewBuilder private func row(_ item: AutofillItem) -> some View {
    if let destination {
      NavigationLink { destination(item) } label: { ItemRow(item: item) }
    } else {
      Button { select(item) } label: { ItemRow(item: item) }.foregroundStyle(.primary)
    }
  }

  private func filter(_ items: [AutofillItem]) -> [AutofillItem] {
    let q = query.trimmingCharacters(in: .whitespaces)
    guard !q.isEmpty else { return items }
    return items.filter { i in ([i.title, i.username] + i.hosts).contains { $0.localizedCaseInsensitiveContains(q) } }
  }
}

extension ItemListView where Destination == EmptyView {
  init(vault: ExtensionVault, serviceIdentifiers: [String], select: @escaping (AutofillItem) -> Void) {
    self.init(vault: vault, serviceIdentifiers: serviceIdentifiers, select: select, destination: nil)
  }
}

struct ItemRow: View {
  let item: AutofillItem

  var body: some View {
    HStack(spacing: 12) {
      Text(String(item.title.first.map { String($0).uppercased() } ?? "?"))
        .font(.headline)
        .foregroundStyle(.white)
        .frame(width: 34, height: 34)
        .background(Circle().fill(indigo))
      VStack(alignment: .leading, spacing: 2) {
        Text(item.title.isEmpty ? (item.hosts.first ?? "（無題）") : item.title).lineLimit(1)
        if !item.username.isEmpty {
          Text(item.username).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
      }
    }
    .contentShape(Rectangle())
  }
}

// MARK: - TextInsertView

struct TextInsertView: View {
  @ObservedObject var vault: ExtensionVault
  let item: AutofillItem
  let insert: (String) -> Void

  var body: some View {
    List {
      Section {
        ItemRow(item: item)
      }
      Section {
        Button("ユーザー名を挿入") { Task { await pick(password: false) } }
          .disabled(item.username.isEmpty)
        Button("パスワードを挿入") { Task { await pick(password: true) } }
      } footer: {
        // §10.7: iOS 18 sometimes drops inserted text; tell the user they can retry.
        Text("文字が入力されないときは、もう一度お試しください。")
      }
    }
    .navigationTitle(item.title)
    .navigationBarTitleDisplayMode(.inline)
  }

  private func pick(password: Bool) async {
    guard let c = await vault.credential(item.id) else { return }
    insert(password ? c.password : c.user)
  }
}
