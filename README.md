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

The app is signed locally with an ad hoc signature. The first launch may require you to open it through Finder’s **Open** context menu. The build does not include Google credentials or connect any account.

## Set up Google access

1. In [Google Cloud Console](https://console.cloud.google.com/), create or choose a project and [enable the Gmail API](https://console.cloud.google.com/apis/library/gmail.googleapis.com).
2. Configure the [Google Auth Platform](https://console.cloud.google.com/auth/overview) for personal use if that choice is available. Otherwise, use **External / Testing** and add each Gmail address you want to connect as a test user. Add the `https://www.googleapis.com/auth/gmail.modify` scope under Data Access if prompted.
3. Under **Clients**, create an OAuth client with application type **Desktop app**. Download its JSON file. Do not put it in the source tree or share it.
4. Open Mail Sorter and choose **Import Desktop OAuth JSON…**. Then choose **Add account** for each Gmail account. Google sign-in opens in your normal browser and returns to the app through `127.0.0.1` on a temporary local port.

Google may show an unverified-app warning for a personal or testing project. Testing-mode authorizations can expire after seven days; reconnect the account in the app if scanning later reports an expired sign-in. A Google Workspace administrator may also block the scope. See Google’s [desktop OAuth guide](https://developers.google.com/identity/protocols/oauth2/native-app) and [personal-use verification exception](https://developers.google.com/identity/protocols/oauth2/production-readiness/restricted-scope-verification).

## Review a backlog

1. Select **All accounts** or one account and choose **Scan mail**. The app reads message metadata and short Gmail snippets; it does not download full message bodies or attachments. Large mailboxes can take time. You can stop a scan.
2. Start with **Suggested**. The initial rule suggests older promotions, social/forum notifications, and mailing-list messages. Starred, important, sent, draft, conversation, and likely transactional messages are protected in the preview. The rules are heuristics, so inspect anything you plan to delete.
3. Use **Rules** to set always-keep senders, senders to suggest, and the age threshold. You can enter one address (`person@example.com`) or domain (`example.com`) per line. Saving rules updates the current preview.
4. Select messages and choose **Stage selected**, or choose **Stage shown suggestions**. The app adds `Mail Sorter/Review` in Gmail. It does not archive, mark read, or delete the messages.
5. Switch to **Review label**, inspect messages, and choose **Move reviewed to Trash…** for selected items. You can choose **Keep selected** at any point; that adds `Mail Sorter/Keep` and removes the review label. Gmail Trash provides the normal recovery window.

The `gmail.modify` scope is required to label and move messages to Trash. The app does not request the broader `mail.google.com` scope or permanently delete messages. [Google’s Gmail API documentation](https://developers.google.com/workspace/gmail/api/auth/scopes) describes the scope.

## Development

```sh
swift test --disable-sandbox
```

There is no live Gmail test in the repository. OAuth and Gmail access are exercised only after you import your own Desktop OAuth client and sign in through the app.
