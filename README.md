# Mailcat

**128 promotions. One concert ticket.** [Watch Mailcat sort them on a Mac in 24 seconds](https://github.com/user-attachments/assets/862f583b-a756-4e77-b0bb-24c617e41397).

https://github.com/user-attachments/assets/862f583b-a756-4e77-b0bb-24c617e41397

<details>
<summary>Video transcript and credits</summary>

A black cat watches envelopes fly through a sorting hall. A concert ticket appears among 128 promotions from the same sender.

In Mailcat, a click starts a scan of Gmail promotions over a year old. Mailcat groups the promotions by mailing list and protects the ticket. The user clicks **Set aside these 128**, confirms the review label and opens **For review**. Nothing moves to Trash. The cat catches a mint envelope.

This illustrated demo uses fictional mail and AI-generated cat footage made with Seedance through Higgsfield. The soundtrack combines [“Stealing Glimpses Of Your Face” by HoliznaCC0](https://freemusicarchive.org/music/holiznacc0/we-drove-all-night/stealing-glimpses-of-your-face/) with [mouse clicks by Kenney](https://kenney.nl/assets/ui-audio). Both audio sources use [CC0](https://creativecommons.org/publicdomain/zero/1.0/).

</details>

Mailcat is a native macOS app for cleaning up a backlog across multiple Gmail accounts. It scans mail, explains why it suggests a message for review, and lets you decide what to keep or set aside. Only messages you explicitly choose from the review list can be moved to Trash. It does not run in the background or create automatic Gmail filters.

The pixel-art cat logo is in `Assets/mailcat-logo-cat-slim.png`. Earlier logo concepts remain alongside it in `Assets`. The build script packages the cat as the Mac app icon.

The app connects directly to Google from your Mac. It has no ChatGPT connection, hosted backend, analytics, or email-content database. It keeps the current scan and Google sign-in tokens in memory. Rules remain in `~/Library/Application Support/MailSorter` so the renamed app uses your existing settings. Mailcat does not use macOS Keychain or request your Mac login password.

## Build and run

Requires macOS 14 or later and Xcode Command Line Tools or Xcode with Swift 6.

```sh
cd mailcat
chmod +x Scripts/build-app.sh
Scripts/build-app.sh
open "dist/Mailcat.app"
```

The app is signed locally with an ad hoc signature. The first launch may require you to open it through Finder’s **Open** context menu. Building the app does not connect any Gmail account.

## Sign in

Open a configured build and choose **Sign in with Google**. Google sign-in opens in your normal browser and returns to the app through `127.0.0.1` on a temporary local port. Choose **Add Google account** to connect another account. Signing in does not start a scan or change mail. Connections last only until you quit the app, so sign in through Google again on the next launch. Google may ask for your Google account password in the browser if you are not already signed in there; Mailcat does not see that password.

Earlier builds saved a Google sign-in token in the login Keychain. This build ignores that old item and leaves it untouched. If you want to remove it yourself, open Keychain Access and search for `local.mail-sorter.gmail-refresh`.

## For builders: configure Google sign-in once

The person building the app supplies a Google Desktop OAuth client. End users do not import a file into Mailcat.

1. In [Google Cloud Console](https://console.cloud.google.com/), create or choose a project and [enable the Gmail API](https://console.cloud.google.com/apis/library/gmail.googleapis.com).
2. Configure the [Google Auth Platform](https://console.cloud.google.com/auth/overview) as **External** if multiple Gmail accounts need to sign in. If the app is in **Testing**, add each account as a test user. Google's **Personal** mode only allows the one Google account that created the app.
3. Under **Clients**, create an OAuth client with application type **Desktop app**. Download its JSON file and save it as `Config/google-client.json` before running the build script. The build copies it into the app. This file is ignored by Git; do not commit it to a public repository.

A source build without `Config/google-client.json` shows a plain “Google sign-in unavailable” message. Google may show an unverified-app warning. External Testing authorizations can expire after seven days; reconnect in the app if needed. A Google Workspace administrator may also block the scope. See Google’s [desktop OAuth guide](https://developers.google.com/identity/protocols/oauth2/native-app) and [Google Auth Platform setup guide](https://support.google.com/cloud/answer/15544987).

## Review a backlog

1. Select **All accounts** or one account, choose a **Scan batch**, then choose **Scan mail**. Start with **All mail**, or focus on Promotions over one year old, Social over one year old, read mail over one year old, or messages over 10 MB that have attachments. A focused scan loads only matching messages; choose **All mail** and scan again to see every review label. The app reads message metadata and short Gmail snippets; it does not download full message bodies or attachments. Large mailboxes can take time. You can stop a scan.
2. Start with **Suggested**. The initial rule suggests older promotions, social/forum notifications, and mailing-list messages. Starred, important, sent, draft, conversation, and likely transactional messages are protected when detected. A focused scan may show only part of a conversation, so Mailcat checks the full conversation again before any Trash move. The rules are heuristics, so inspect anything you plan to delete.
3. Use **Rules** to set always-keep senders, senders to suggest, and the age threshold. You can enter one address (`person@example.com`) or domain (`example.com`) per line. Saving rules updates the current preview.
4. **Suggested** groups messages by sender, mailing list, or subject. Mailing-list grouping uses the `List-ID` header when available and falls back to sender; subject grouping treats reply prefixes as the same subject. Inspect the messages, then choose **Keep** or **Set aside** for selected messages or the shown group. **Keep** adds `Mail Sorter/Keep`; **Set aside** adds `Mail Sorter/Review`. These existing Gmail label names remain in use so messages you already reviewed stay visible after the app rename. Both leave messages in Gmail without archiving, marking read, or deleting them. You can leave a group for later. You can also manually set aside messages from **Other**; protected messages cannot be set aside in the app.
5. Open **For review** to inspect set-aside messages with the same grouping choices. The original reason remains visible. Choose **Keep** for anything you want to save, or explicitly choose **Move to Trash…** for selected messages or a shown group. Trash always requires a separate confirmation, and the app rechecks its protection rules, the full conversation, and current Gmail labels before moving each message. Gmail provides its normal recovery window.

Use the **Gmail category** buttons to browse Promotions, Social, or Updates within the current view. Choose **All mail** to see messages in a category even if they are not suggestions. Category browsing is read-only; Updates can include receipts and account notices, so it is not suggested automatically.

Use **Largest first** to rank messages and review groups by estimated message size. The size includes the message, not just its attachments, and is an estimate rather than an exact storage saving. Without that option, groups stay in A–Z order while counts change. Confirmed Trash moves check up to four messages at a time, show progress, and update the list once the batch finishes.

The `gmail.modify` scope is required to label and move messages to Trash. The app does not request the broader `mail.google.com` scope or permanently delete messages. [Google’s Gmail API documentation](https://developers.google.com/workspace/gmail/api/auth/scopes) describes the scope.

## Development

```sh
swift test --disable-sandbox
```

There is no live Gmail test in the repository. OAuth and Gmail access are exercised only after a Google client is included in a local build and a person signs in through the app.
