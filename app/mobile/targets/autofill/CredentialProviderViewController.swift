// Spec §10.2: the entry points iOS calls on the credential provider extension.
import AuthenticationServices
import SwiftUI

final class CredentialProviderViewController: ASCredentialProviderViewController {
  private var host: UIHostingController<RootView>?

  /// QuickType suggestion tapped: no UI and no biometrics are possible here, so always ask the
  /// OS to show the extension (it then calls prepareInterfaceToProvideCredential).
  override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
    extensionContext.cancelRequest(withError: ASExtensionError(.userInteractionRequired))
  }

  override func prepareInterfaceToProvideCredential(for credentialRequest: any ASCredentialRequest) {
    guard let id = credentialRequest.credentialIdentity.recordIdentifier else {
      extensionContext.cancelRequest(withError: ASExtensionError(.credentialIdentityNotFound))
      return
    }
    show(.record(id: id))
  }

  override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
    show(.list(serviceIdentifiers: serviceIdentifiers.map(\.identifier)))
  }

  @available(iOS 18.0, *)
  override func prepareInterfaceForUserChoosingTextToInsert() {
    show(.textToInsert)
  }

  private func show(_ request: AutofillRequest) {
    let ctx = extensionContext
    let actions = ExtensionActions(
      cancel: { ctx.cancelRequest(withError: ASExtensionError(.userCanceled)) },
      provide: { user, password in
        ctx.completeRequest(withSelectedCredential: ASPasswordCredential(user: user, password: password), completionHandler: nil)
      },
      insertText: { text in
        if #available(iOS 18.0, *) { ctx.completeRequest(withTextToInsert: text, completionHandler: nil) }
      },
      // The registered identity is stale; the app replaces the whole list on its next unlock (§10.4).
      notFound: { ctx.cancelRequest(withError: ASExtensionError(.credentialIdentityNotFound)) })
    host?.willMove(toParent: nil)
    host?.view.removeFromSuperview()
    host?.removeFromParent()
    let h = UIHostingController(rootView: RootView(request: request, actions: actions))
    addChild(h)
    h.view.frame = view.bounds
    h.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    view.addSubview(h.view)
    h.didMove(toParent: self)
    host = h
  }
}
