# Mail Sorter

Mail Sorter is a native macOS app for cleaning up a backlog across multiple Gmail accounts. It scans mail, explains why it suggests a message for review, and lets you apply a Gmail review label. Only messages you have staged and selected can be moved to Trash. It does not run in the background or create automatic Gmail filters.

The pixel-art cat logo is in `Assets/mail-sorter-logo-cat-slim.png`. Earlier logo concepts remain alongside it in `Assets`. The build script packages the cat as the Mac app icon.

The app connects directly to Google from your Mac. It has no ChatGPT connection, hosted backend, analytics, or email-content database. It keeps the current scan in memory, stores rules and account names in `~/Library/Application Support/MailSorter`, and stores Gmail refresh tokens in your macOS Keychain.

## Build and run

Requires macOS 14 or later and Xcode Command Line Tools or Xcode with Swift 6.

```sh
cd mail-sorter
chmod +x Scripts/build-app.sh
Scripts/build-app.sh
open "dist/Mail Sorter.app"
```

The app is signed locally with an ad hoc signature. The first launch may require you to open it through Finder’s **Open** context menu. Building the app does not connect any Gmail account.

## Sign in

Open a configured build and choose **Sign in with Google**. Google sign-in opens in your normal browser and returns to the app through `127.0.0.1` on a temporary local port. Choose **Add Google account** to connect another account. Signing in does not start a scan or change mail.

## For builders: configure Google sign-in once

The person building the app supplies a Google Desktop OAuth client. End users do not import a file into Mail Sorter.

1. In [Google Cloud Console](https://console.cloud.google.com/), create or choose a project and [enable the Gmail API](https://console.cloud.google.com/apis/library/gmail.googleapis.com).
2. Configure the [Google Auth Platform](https://console.cloud.google.com/auth/overview) as **External** if multiple Gmail accounts need to sign in. If the app is in **Testing**, add each account as a test user. Google's **Personal** mode only allows the one Google account that created the app.
3. Under **Clients**, create an OAuth client with application type **Desktop app**. Download its JSON file and save it as `Config/google-client.json` before running the build script. The build copies it into the app. This file is ignored by Git; do not commit it to a public repository.

A source build without `Config/google-client.json` shows a plain “Google sign-in unavailable” message. Google may show an unverified-app warning. External Testing authorizations can expire after seven days; reconnect in the app if needed. A Google Workspace administrator may also block the scope. See Google’s [desktop OAuth guide](https://developers.google.com/identity/protocols/oauth2/native-app) and [Google Auth Platform setup guide](https://support.google.com/cloud/answer/15544987).

## Review a backlog

1. Select **All accounts** or one account and choose **Scan mail**. The app reads message metadata and short Gmail snippets; it does not download full message bodies or attachments. Large mailboxes can take time. You can stop a scan.
2. Start with **Suggested**. The initial rule suggests older promotions, social/forum notifications, and mailing-list messages. Starred, important, sent, draft, conversation, and likely transactional messages are protected in the preview. The rules are heuristics, so inspect anything you plan to delete.
3. Use **Rules** to set always-keep senders, senders to suggest, and the age threshold. You can enter one address (`person@example.com`) or domain (`example.com`) per line. Saving rules updates the current preview.
4. Select messages and choose **Stage selected**, or choose **Stage shown suggestions**. The app adds `Mail Sorter/Review` in Gmail. It does not archive, mark read, or delete the messages.
5. After staging, the app opens **Review label** automatically. Inspect messages and choose **Move reviewed to Trash…** for selected items. You can choose **Keep selected** at any point; that adds `Mail Sorter/Keep` and removes the review label. Gmail Trash provides the normal recovery window.

The `gmail.modify` scope is required to label and move messages to Trash. The app does not request the broader `mail.google.com` scope or permanently delete messages. [Google’s Gmail API documentation](https://developers.google.com/workspace/gmail/api/auth/scopes) describes the scope.

## Development

```sh
swift test --disable-sandbox
```

There is no live Gmail test in the repository. OAuth and Gmail access are exercised only after a Google client is included in a local build and a person signs in through the app.
