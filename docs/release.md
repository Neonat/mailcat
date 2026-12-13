# Release Mailcat for macOS

This guide is for maintainers. The configured app lets people sign in through Google without setting up a project. A release build never reads the development client or imports a user's Google configuration.

| Build command | Output | Use |
| --- | --- | --- |
| `Scripts/build-app.sh` | `dist/Mailcat.app` | Private development. May contain a Desktop client JSON file. |
| `Scripts/build-app.sh --preview` | `dist/preview/Mailcat.app` | Test the distribution sign-in flow locally. Ad hoc signature only. |
| `Scripts/build-app.sh --release` | `dist/release/Mailcat.zip` and checksum | Developer ID signature, notarization and Gatekeeper checks. No automatic upload to GitHub. |

## Configure the distribution client once

1. Keep a [separate Google Cloud project for production](https://developers.google.com/identity/protocols/oauth2/policies). Enable the Gmail API. Use an External audience in Testing with designated test accounts during development.
2. In Google Auth Platform, create an [iOS client for macOS](https://developers.google.com/identity/sign-in/ios/start-integrating) with bundle ID `io.github.neonat.mailcat`. Save its downloaded plist as `Config/google-macos.plist`. Keep all client files out of Git.
3. Configure the [homepage](https://neonat.github.io/mailcat/) and [privacy policy](https://neonat.github.io/mailcat/privacy.html). Verify ownership of the authorized domain in [Search Console](https://search.google.com/search-console/) using a project owner or editor. Keep the Google verification file in `docs/`. Check the [brand verification requirements](https://developers.google.com/identity/verification/authentication-verification) separately.

The package contains only the app’s bundle ID, public OAuth client ID and reversed client ID as a callback scheme. The IDs are visible to anyone who inspects the app. The app uses a system browser session, a fresh state value and a proof key (PKCE) for each sign-in. Tokens stay in memory.

## Test sign-in and prepare Google review

Run `swift test`, then build the preview. On the build Mac, open `dist/preview/Mailcat.app`. Check cancellation, successful sign-in, a second account, disconnect and quit. Confirm scanning makes no changes. Use disposable sample messages in a test account for the label and Trash checks.

Request only [`gmail.modify`](https://developers.google.com/workspace/gmail/api/auth/scopes). Suggested justification for Google’s review:

> Mailcat lets users review an existing Gmail backlog on their Mac. It reads message metadata to group messages and suggest which ones to review. Users apply Keep or Review labels and can move reviewed messages to Trash after a separate confirmation. Read-only access cannot modify messages, and label management alone cannot apply labels to individual messages. Mailcat does not send email or permanently delete messages. It connects directly to Google, processes messages on the device and has no backend that receives Google user data.

Prepare an [unlisted walkthrough for Google](https://support.google.com/cloud/answer/13804565?hl=en) using the actual release client. Show the English consent screen, the requested permission, a scan, the label actions and a confirmed move of test mail to Trash. Exclude passwords, tokens and personal mail. The public product demo uses fictional mail and omits consent.

Keep changes to the Google audience separate from building the app. When ready for public review, follow the [Verification Center](https://console.cloud.google.com/auth/verification) to switch from Testing, submit the brand and [restricted scope](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification), and resolve any further checks Google requests. Switching to production alone does not verify the app.

## Sign and notarize

Install a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) with its private key on the build Mac. Save an [Apple notarytool profile](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) in Keychain. The profile is for the maintainer’s release process only.

```sh
export DEVELOPER_ID_APPLICATION="Developer ID Application: Your Name (TEAMID)"
export NOTARY_PROFILE="mailcat-notary"
swift test
Scripts/build-app.sh --release
(cd dist/release && shasum -a 256 -c Mailcat.zip.sha256)
```

The script builds both Mac architectures, signs with hardened runtime and a secure timestamp, submits the app to Apple, staples the accepted ticket and checks Gatekeeper. A failed run can leave a previous release in place. Check the build output before publishing.

After Google approval, test the signed app on a clean Mac with a non-tester account. Publish only the new `Mailcat.zip` and `Mailcat.zip.sha256` from `dist/release/`. Update the homepage and README with the tested download link. Keep the local app, previews and the rest of `dist/` private.
