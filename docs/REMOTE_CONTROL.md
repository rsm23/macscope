# MacScope Remote Control v1

MacScope Remote is an opt-in three-part system:

```text
Expo app <-> Cloudflare Worker / EnvironmentRoom Durable Object <-> MacScope
                         |
                         +-> D1 control plane and Expo Push Service
```

The Mac opens the only long-lived connection. The relay never needs an inbound Mac port and never stores live telemetry. MacScope continues to use its existing `TelemetryEngine`; `AppModel` forwards the already-produced `SystemSnapshot` to the remote adapter only while an authorized mobile subscriber is present.

## Repository layout

- `Sources/MacScope/RemoteControlClient.swift`: outbound Mac WebSocket, Keychain identity, policy enforcement, and adapters to the existing Feature Hub, macOS feature gateway, and utility controller.
- `Sources/MacScopeMCPBridge/RemoteControl.swift`: versioned shared protocol, compact metric frame, role model, risk classification, prepare/apply policy, expiry, and replay protection.
- `Sources/MacScope/RemoteSettingsView.swift`: local enable switch, owner QR, invitations, allowlist controls, members, audit, and reset.
- `relay/`: Cloudflare Worker, D1 migration, hibernating SQLite Durable Object, Expo push delivery/receipts, and relay tests.
- `mobile/`: Expo Router application for iOS and Android.

The mobile surfaces include the compact one-second metric stream, on-demand redacted snapshot sections, searchable process telemetry, typed utility questions, confirmation/result screens, and a direct Library for captures and clipboard content. Process termination revalidates both PID and process start time before sending `SIGTERM`.

## Deploy the relay

```bash
cd relay
pnpm install
pnpm wrangler login
pnpm wrangler d1 create macscope-remote
```

Copy the returned database ID into `relay/wrangler.toml`, replace `PUBLIC_BASE_URL` with the final `https://<worker>.<account>.workers.dev` origin, then run:

```bash
pnpm db:migrate:remote
pnpm deploy
```

The checked-in production configuration currently targets `https://macscope-remote.macscope-relay.workers.dev` and the `macscope-remote` D1 database.

If Expo push access-token security is enabled for the Expo project, add the matching relay secret:

```bash
pnpm wrangler secret put EXPO_ACCESS_TOKEN
```

For local relay work, run `pnpm db:migrate:local` followed by `pnpm dev`, then use `http://localhost:8787` in MacScope. Production pairing accepts HTTPS only.

## Configure MacScope

1. Open **Settings -> Remote control**.
2. Enter the deployed `workers.dev` URL and a recognizable Mac name.
3. Enable remote access. MacScope creates its stable environment identity and stores its secret in Keychain.
4. Leave every write category disabled until it is intentionally needed.
5. Create and scan the owner QR. Later invitations are single-use, expire after ten minutes, and can assign viewer, operator, or owner.

Disabling Remote stops all network activity. Reset Remote revokes the environment, closes live sockets, removes the Mac credential from Keychain, and requires every device to pair again.

## Configure and build the Expo app

```bash
cd mobile
pnpm install
EXPO_NO_DOTENV=1 EXPO_NO_CLIENT_ENV_VARS=1 pnpm dlx eas-cli project:info
```

The app is linked to the `@rsm23/macscope-remote` EAS project. For local UI work, use `pnpm start`. Camera scanning, native notifications, and device authentication must also be checked in a development or internal build on physical devices:

```bash
EXPO_NO_DOTENV=1 EXPO_NO_CLIENT_ENV_VARS=1 pnpm dlx eas-cli build --profile production --platform android
EXPO_NO_DOTENV=1 EXPO_NO_CLIENT_ENV_VARS=1 pnpm dlx eas-cli build --profile production --platform ios
```

The production profile produces an Android App Bundle for Google Play and an iOS archive for App Store Connect. The first iOS production build must validate or create App Store distribution credentials interactively; subsequent GitHub Actions builds can use the validated remote EAS credentials non-interactively.

`.github/workflows/mobile.yml` runs the mobile test, typecheck, lint, and Expo Doctor checks for mobile changes. Its manual dispatch starts both production store builds when an `EXPO_TOKEN` repository secret is present. Both local commands and CI explicitly disable Expo `.env` loading.

## Security properties

- Long-lived Mac and mobile credentials are sent only in authorization headers and stored in Keychain or SecureStore.
- URLs contain only one-time pairing material in the fragment or a one-use, 60-second WebSocket ticket.
- Access tokens last 15 minutes; refresh tokens rotate and are revoked with their member/device.
- The relay overwrites client-supplied actor and role claims. MacScope independently rechecks role, local allowlist, known action, risk, permission, feature writability, expiry, and one-time approval.
- Every command expires after 15 seconds. Applied command IDs remain blocked for ten minutes. Offline commands fail immediately and are never retained.
- Sensitive and destructive actions require exact prepare/apply details and device authentication. macOS preference results carry a bounded undo token that uses the same authenticated flow.
- Process names, paths, clipboard data, artifacts, and command arguments are absent from metric frames, pushes, and the 30-day audit log.

## Verification

```bash
swift test
cd relay && pnpm test && pnpm check
cd ../mobile && pnpm test && pnpm check && pnpm lint
```

Before release, deploy a staging relay and repeat the end-to-end matrix on one physical iOS device and one physical Android device: pair all roles, observe one-second metrics, exercise Feature Hub and macOS prepare/apply/undo, test utility risk levels and biometric cancellation, receive a background alert, revoke a device, and prove that commands sent while the Mac is offline never execute after reconnect.

## MacScope Remote 1.1.1

On an unpaired device, **Explore demo** runs locally with sample metrics, historical trends, active timer and Keep Awake state, application and process lists, clipboard items and simulated utility confirmations. It never redeems a pairing or connects to a relay. Exit from Overview or Settings. Real monitoring requires a paired Mac.

Notifications start off. iOS uses APNs and Android uses FCM v1 through Expo Push on the high-priority `macscope-alerts` channel. The app renews opted-in registrations on startup, foregrounding and token rotation. Failed token requests leave the previous registration intact. Check both the Mac's push settings and the per-device switches when testing delivery.

Android production builds use the EAS project file secret `ANDROID_GOOGLE_SERVICES_FILE`. For a local Android release, set it to the absolute path of the Firebase Android client configuration before prebuild. The Firebase package must match `com.seifelmoulouk.macscope.remote`. Keep the separate FCM v1 sender key in EAS credentials. Never bundle it with the app or add it to Git. Open-source builds without Firebase configuration can run without remote Android push registration.

On iOS, enable **Settings → Live Activities → Show Mac sessions** for a paired Mac. While connected, MacScope Remote displays Focus, Break, Timer, Stopwatch and Keep Awake in one Live Activity. The Lock Screen and expanded Dynamic Island can show both sessions. iOS advances the clock from the last reading, including while the app is suspended. Reopen the app to sync remote starts, pauses, stops or adjustments. Expired readings prompt a refresh. Demo mode never creates an activity. The widget shows no Mac names, processes or usage metrics.

Overview now supports up to 6 customizable **Pinned Quick Actions**, an **Active on Mac** session card for running Focus Timers and Keep Awake assertions, and `Live 1m / 1h / 6h / 24h` **Historical Trends** backed by MacScope's local SQLite rollups.

The Expo config plugins in `mobile/plugins/with-ios-scene.js`, `mobile/plugins/with-ios-live-activity.js`, and `mobile/plugins/with-android-fcm.js` configure UIKit scene startup, the ActivityKit bridge and embedded WidgetKit extension, and optional Android FCM credentials. The iOS prebuild requires Ruby with the `xcodeproj` gem. Sign `com.seifelmoulouk.macscope.remote.LiveActivity` with its own profile and the same distribution certificate as the host app. Include them when regenerating native projects. Use normal simulator signing so Keychain has the simulated application identifier. An unsigned build cannot read stored pairings. Verify both displays on iPhone Duo after changing scene plugins.

Check [review instructions](../mobile/store-listing/review.md) and the [privacy policy](https://www.seifelmoulouk.com/macscope-remote-privacy.html) when updating store declarations.
