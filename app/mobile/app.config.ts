// Spec §16.1. Plugins whose native code does not exist yet are kept as TODO comments.
import type { ConfigContext, ExpoConfig } from 'expo/config';

// Build-time settings, read by `expo prebuild` / `expo run:ios` (shell or app/mobile/.env). They are
// not EXPO_PUBLIC_*, so nothing here is bundled into the app.
//   LV_BUNDLE_ID      Bundle identifier. Apple requires it to be unique, so a real build sets it
//                     (§19 Q8); the default is a placeholder.
//   LV_APPLE_TEAM_ID  Team ID written into the Xcode project, so `prebuild --clean` keeps signing.
//   LV_IOS_PUSH=0     Leave out the aps-environment entitlement. A free Apple ID (personal team)
//                     cannot sign it; approvals then work by opening the app (§13.7, AC-35).
//   LV_IOS_AUTOFILL=1 Build the AutoFill credential provider extension (targets/autofill, §10) with
//                     the App Group and shared Keychain group it needs. A free Apple ID cannot
//                     sign the AutoFill capability, so this is off by default; the simulator works.
const BUNDLE_ID = readBundleId();
// Android package names do not allow '-'; the usual mapping of such a domain is '_'.
const ANDROID_PACKAGE = BUNDLE_ID.replace(/-/g, '_');
const APPLE_TEAM_ID = readAppleTeamId();
const IOS_PUSH = process.env.LV_IOS_PUSH !== '0';
const IOS_AUTOFILL = process.env.LV_IOS_AUTOFILL === '1';

function readBundleId(): string {
  const v = process.env.LV_BUNDLE_ID?.trim() || 'com.example.localvault';
  if (!/^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$/.test(v)) {
    throw new Error(`LV_BUNDLE_ID is not a valid bundle identifier: ${v}`);
  }
  return v;
}

function readAppleTeamId(): string | undefined {
  const v = process.env.LV_APPLE_TEAM_ID?.trim();
  if (!v) return undefined;
  if (!/^[A-Z0-9]{10}$/.test(v)) throw new Error(`LV_APPLE_TEAM_ID must be 10 characters: ${v}`);
  return v;
}

export default ({ config }: ConfigContext): ExpoConfig => ({
  ...config,
  // `name` is also the Xcode project / scheme name, so it stays the identifier. The name people
  // see is うちカギ (CFBundleDisplayName below).
  // TODO(native wave): Android label (strings.xml app_name) once the Android build is in scope.
  name: 'LocalVault',
  slug: 'localvault',
  scheme: 'localvault',
  version: '0.4.0',
  orientation: 'portrait',
  userInterfaceStyle: 'automatic',
  // New Architecture is always on in SDK 58 / RN 0.88 (the flag no longer exists).
  icon: './assets/icon.png',
  ios: {
    bundleIdentifier: BUNDLE_ID,
    supportsTablet: false,
    ...(APPLE_TEAM_ID ? { appleTeamId: APPLE_TEAM_ID } : {}),
    infoPlist: {
      CFBundleDisplayName: 'うちカギ',
      NSFaceIDUsageDescription: '保存したログイン情報を保護するために Face ID を使用します',
      NSCameraUsageDescription: 'PC の登録や復旧で QR コードを読み取るためにカメラを使用します',
      ITSAppUsesNonExemptEncryption: false,
      // Read by VaultKit's SharedContainer: vault files and Keychain items go to the App Group
      // and the shared Keychain group, where the extension can read them.
      ...(IOS_AUTOFILL
        ? { LVSharedAccess: true, LVAppIdentifierPrefix: '$(AppIdentifierPrefix)' }
        : {}),
    },
    ...(IOS_AUTOFILL
      ? {
          entitlements: {
            'com.apple.developer.authentication-services.autofill-credential-provider': true,
            'com.apple.security.application-groups': [`group.${BUNDLE_ID}`],
            'keychain-access-groups': [`$(AppIdentifierPrefix)${BUNDLE_ID}.shared`],
          },
        }
      : {}),
  },
  android: {
    package: ANDROID_PACKAGE,
    allowBackup: false,
    // TODO(native wave): googleServicesFile: './google-services.json' (FCM)
    permissions: ['android.permission.CAMERA', 'android.permission.POST_NOTIFICATIONS'],
    adaptiveIcon: { foregroundImage: './assets/adaptive-icon.png', backgroundColor: '#1F4A86' },
  },
  plugins: [
    'expo-router',
    [
      'expo-build-properties',
      { ios: { deploymentTarget: '17.0' }, android: { minSdkVersion: 30 } },
    ],
    ['expo-notifications', { enableRemoteNotifications: IOS_PUSH }],
    ['expo-camera', { cameraPermission: 'QR コードを読み取るためにカメラを使用します' }],
    // targets/autofill (§10.1). Only with LV_IOS_AUTOFILL=1: otherwise the target is not generated.
    ...(IOS_AUTOFILL ? ['@bacons/apple-targets'] : []),
    // TODO(native wave): './plugins/with-psl',
    // TODO(native wave): './plugins/with-network-security-config',
    // TODO(native wave): './plugins/with-ios-privacy-cover',
  ],
  experiments: { typedRoutes: true },
});
