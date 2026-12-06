# Ezi Comments for iOS

Lets reviewers comment on the screens of an iOS app: the SDK freezes the current screen,
the reviewer places a pin or draws a region, writes a comment and posts it. The thread, the
screenshot and the device details appear in the Ezi Comments dashboard, where the project's
owners approve it for an AI fix.

Setup guide: <https://ezicomment.com/docs/mobile/ios>. MIT licensed; using the SDK with an
Ezi Comments workspace needs the iOS mobile add-on (or the trial).

## Install

Swift Package Manager, in `Package.swift`:

```swift
.package(url: "https://github.com/ezicomment/ezi-comments-ios", from: "1.1.0")
```

In Xcode: File > Add Package Dependencies, enter
`https://github.com/ezicomment/ezi-comments-ios`, choose "Up to Next Major Version" from
`1.1.0`, then add the `EziComments` product to the app target.

## Requirements

- iOS 16 or later (iPhone and iPad), UIKit or SwiftUI apps.
- Xcode 26 (Swift 6 language mode), Swift Package Manager.
- The project's public key (`pk_...`) and, under **Allowed apps** in the dashboard, the app's
  bundle id for the iOS platform. Requests from any other app answer `APP_NOT_ALLOWED`.
- A signed host app. The reviewer's token is kept in the Keychain, which the system only
  grants to signed apps. On the simulator "Sign to Run Locally" is enough; an unsigned build
  (`CODE_SIGNING_ALLOWED = NO`) cannot keep a sign-in.

## Configure

Configure once at launch, and keep the SDK out of release builds with `#if DEBUG` (or a
build setting of your own):

```swift
import EziComments

func application(_ application: UIApplication,
                 didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    #if DEBUG
    do {
        EziComments.configure(try EziConfiguration(
            projectKey: "pk_your-project-key",
            endpoint: "https://comments.example.com",
            enabled: true,
            launcher: true,      // floating button, off by default
            shakeToOpen: true    // shake to open, off by default
        ))
    } catch {
        print("ezi-comments is not configured: \(error.localizedDescription)")
    }
    #endif
    return true
}
```

- `endpoint` is an `https` origin, or `http` on `localhost`, `127.0.0.1` or `[::1]`. Debug
  builds (the Swift `DEBUG` flag) also accept `http` to a private-network host (`10/8`,
  `172.16/12`, `192.168/16`, or a name ending in `.local`), so a device on the same Wi-Fi can
  reach a workstation; release builds keep the loopback-only rule. Allow local networking in
  the app's ATS settings (`NSAllowsLocalNetworking`) for any `http` endpoint. On the hosted
  service the endpoint is `https://ezicomment.com`; a self-hosted server uses its own origin.
- `enabled: false` turns every call into a no-op: no window, no sensor, no request.
- Open the review UI from your own debug menu with `EziComments.show()`; close it with
  `EziComments.hide()`. `EziComments.signOut()` signs the reviewer out; when the server
  cannot be reached the token is removed on the device and the sign-out is retried at the
  next launch.

## Sign in with Google

When the server offers Google (hosted service, or a self-hosted server with a Google OAuth
client), the sign-in step shows **Continue with Google** above the emailed code. The SDK
reads `GET /api/auth/sign-in-methods`; a server without Google, or an older one that
answers 404, keeps the emailed code only.

- Google runs in the system browser (`ASWebAuthenticationSession`), never in a web view.
  iOS first asks "“Your App” Wants to Use “ezicomment.com” to Sign In"; this is standard
  system behaviour. A Google login already in Safari is reused.
- The result comes back on a custom URL scheme derived from the bundle id: lower case,
  `_` replaced by `-`, plus `.ezicomments` (`com.example.my_app` gives
  `com.example.my-app.ezicomments`). The session intercepts that scheme itself, so the app
  needs **no URL type in `Info.plist`** and no `openURL` handling.
- The bundle id must be listed for the iOS platform under **Allowed apps**, as for every
  other request. A bundle id that forms no scheme (it must start with a letter and contain
  only letters, digits, `.`, `-` and `_`) hides the Google button; debug builds log why.
- The code in the redirect is useless without the PKCE verifier the SDK keeps in memory, and
  the token is stored in the Keychain like an emailed-code sign-in.

## Screen ids

Threads are grouped by screen: `app://<bundle id>/<screen id>`. Name each screen:

```swift
// UIKit: named while this view controller is on top.
override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    EziComments.setScreen("checkout", for: self)
}

// SwiftUI: named from appear to disappear.
CheckoutView().eziScreen("checkout")
```

Without an id the SDK uses the top view controller's class name. Ids are 1 to 200
characters without control characters; an invalid id is ignored.

## View hints

When a pin lands on a view with an `accessibilityIdentifier`, the identifier is sent as a
view hint, so the person or agent fixing the thread can find the view in code. UIKit
identifiers are read reliably. SwiftUI identifiers are only exposed to assistive clients,
so on SwiftUI screens the hint is best effort and usually absent.

## Screenshots and privacy

- The screenshot covers only the app's own windows (on iPad: only this window in Split View,
  Slide Over or Stage Manager), at most 2000 px on the long edge, JPEG, at most 10 MiB. It
  uploads after the thread exists and never blocks posting.
- Not captured: DRM-protected video, the software keyboard and system alerts, which are drawn
  outside the app.
- Mask sensitive views with `.eziRedacted()` (SwiftUI) or `EziComments.redact(view)`
  (UIKit), or return rects from `redactedRects`. Return `false` from `shouldCapture` for
  screens that must never be captured; the comment then posts without a screenshot and the
  composer says why.
- When the project turns screenshots off, nothing is uploaded.
- The token is a Keychain generic password (`AfterFirstUnlockThisDeviceOnly`, not
  synchronized, in the app's default access group). The SDK sends no cookies.
- The package ships `PrivacyInfo.xcprivacy`: no tracking and no collected data types;
  required-reason APIs `UserDefaults` (`CA92.1`, the launcher position) and file timestamps
  (`C617.1`, removing the SDK's own stale capture files).

