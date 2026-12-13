# Mailcat

<img align="right" src="Assets/mailcat-logo-cat-slim.png" width="88" height="88" alt="A black cat holding an envelope">

Mailcat helps you sort old mail across multiple Gmail accounts on your Mac. Review messages by sender, mailing list, or subject. **Mailcat never moves mail to Trash without your confirmation.**

**Private testing** · If you have the configured Mac app, choose **Sign in with Google**. You don’t need a Google Cloud project. Public downloads aren’t available yet.

[Review mail](#review-mail) · [Privacy policy](https://neonat.github.io/mailcat/privacy.html) · [Build from source](#build-from-source) · [Get help](#get-help)

https://github.com/user-attachments/assets/862f583b-a756-4e77-b0bb-24c617e41397

[Watch the 24-second demo](https://github.com/user-attachments/assets/862f583b-a756-4e77-b0bb-24c617e41397) · 128 promotions and one concert ticket, all from the same sender.

<details>
<summary>Video transcript and credits</summary>

A black cat watches envelopes fly through a sorting hall. A concert ticket appears among 128 promotions from the same sender.

The user scans Gmail promotions over a year old. Mailcat groups the promotions by mailing list and protects the ticket. The user clicks **Set aside these 128**, confirms the review label, and opens **For review**. Nothing moves to Trash. The cat catches a mint envelope.

The demo uses fictional mail and AI-generated cat footage made with Seedance through Higgsfield. The soundtrack pairs [Stealing Glimpses Of Your Face by HoliznaCC0](https://freemusicarchive.org/music/holiznacc0/we-drove-all-night/stealing-glimpses-of-your-face/) with [mouse clicks by Kenney](https://kenney.nl/assets/ui-audio). Both audio sources use [CC0](https://creativecommons.org/publicdomain/zero/1.0/).

</details>

## Build from source

You'll need **macOS 14 or later** and **Swift 6** through Xcode or the Xcode Command Line Tools. Already have a configured app? [Start your first scan](#review-mail).

1. Clone the repository and create the configuration folder.

   ```sh
   git clone https://github.com/Neonat/mailcat.git
   cd mailcat
   mkdir -p Config
   ```

2. For a personal source build, [set up a development client](docs/google-sign-in.md). Save it as `Config/google-client.json`. Without a client you can launch the app and run tests, but sign-in is unavailable.

3. Build and open the app.

   ```sh
   Scripts/build-app.sh
   open dist/Mailcat.app
   ```

Keep this development copy private. It includes your client file. Maintainers can [build a separate distribution package](docs/release.md).

## Review mail

For a first pass, try the same batch as the demo.

1. Choose **Sign in with Google** and finish in your browser. Use **Add Google account** for each additional account.
2. Select one account or **All accounts**. Set **Scan batch** to **Promotions over 1 year old** and choose **Scan mail**.
3. Open **Suggested**. Use **Group by** to switch between **Sender**, **Mailing list**, and **Subject**. Check the reason under each subject.
4. Choose **Keep** or **Set aside** for individual messages or the whole group. Use **Next group** to decide later.
5. Open **For review** to revisit messages you set aside. Check the selection before you confirm a move to Trash.

| Action | What changes in Gmail |
| --- | --- |
| **Scan mail** | Nothing. Mailcat builds a preview and skips Spam and Trash. |
| **Keep** | Adds `Mail Sorter/Keep` and removes the review label if present. |
| **Set aside** | Adds `Mail Sorter/Review`. Find the message in **For review**. |
| **Move selected to Trash…** | Moves only reviewed messages you confirm. Mailcat rechecks labels, conversation size, and protection rules first. |

Neither label archives mail or marks it as read. Mailcat never empties Trash or permanently deletes messages.

<details>
<summary>How suggestions and protection work</summary>

By default, Mailcat suggests promotions, social notifications, forum posts, and mailing list messages at least 30 days old.

Open **Rules** to change the age threshold or choose senders to keep or suggest. Enter one address or domain per line. Always-keep rules take priority. Choose **Save rules** to update the preview.

Mailcat protects starred, important, sent, and draft mail. It also checks for conversations, senders you always keep, and subject words such as `receipt` or `ticket`. These checks can miss important messages.

You can set aside messages in **Other**. You cannot set aside messages in **Protected**.

</details>

<details>
<summary>How to narrow a scan or find missing messages</summary>

- Use **Scan batch** to load promotions, social notifications, or read mail over a year old. You can also scan messages over 10 MB with attachments. Choose **Stop scan** to stop early.
- **Mailing list** uses the `List-ID` header when available and falls back to the sender. **Subject** ignores prefixes like `Re:` and `Fwd:`. Groups stay separate across accounts.
- **Gmail category** filters the current results by **Promotions**, **Social**, or **Updates**. The Updates category alone never triggers a suggestion.
- **Largest first** sorts groups and messages by estimated total size, including attachments.
- To find a missing review item, set **Scan batch** to **All mail** and choose **Scan mail** again. Clear the search, select **All categories**, and open **For review**.

</details>

## Privacy and permissions

Mailcat connects directly to Google. It has no hosted backend or analytics. It scans only on request and never creates Gmail filters.

| Data | How Mailcat handles it |
| --- | --- |
| Account access | You sign in through your browser. Google handles your password. Quitting Mailcat clears the session tokens. |
| Mail | Scans use headers, labels, size estimates, and short snippets. Results stay in memory. Mailcat does not download full bodies or attachments. |
| Rules | Mailcat saves them in `~/Library/Application Support/MailSorter/preferences.json`. |

Mailcat requests [`gmail.modify`](https://developers.google.com/workspace/gmail/api/auth/scopes) to read mail, apply labels, and move reviewed messages to Trash. Google also allows sending with this permission. Mailcat has no send function.

To revoke access, remove Mailcat in your [Google Account](https://myaccount.google.com/connections). See the [privacy policy](https://neonat.github.io/mailcat/privacy.html) for storage and removal details.

## Development

Run the tests from the repository root. They use sample messages and a local sign-in callback. No Google credentials are required.

```sh
swift test
```

## Get help

For sign-in errors, see [Troubleshooting](docs/google-sign-in.md#troubleshooting). For other problems, [open an issue](https://github.com/Neonat/mailcat/issues) with your macOS version and steps to reproduce. Remove email addresses, message content, and credentials before posting.
