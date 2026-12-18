# Spec §4.3: the extension links the same VaultKit pod as the app (vault-core). Evaluated inside
# `target 'autofill' do ... end` at the end of the Podfile by @bacons/apple-targets.
pod 'VaultKit', :path => '../modules/vault-kit/ios'
