# Set up Google sign-in for Mailcat

Follow this guide once if you [build Mailcat from source](../README.md#build-from-source). The Google client file identifies the app. Each account owner still signs in through Google.

If your copy already shows **Sign in with Google**, [start your first scan](../README.md#review-mail).

## Configure your Google project

For several Gmail accounts, choose **External**. [Google's Personal mode](https://support.google.com/cloud/answer/15544987?hl=en) allows only the project creator to sign in. You cannot switch a Personal project to External.

1. Create or select a project in the [Google Cloud console](https://console.cloud.google.com/).
2. In that project, [enable the Gmail API](https://console.cloud.google.com/apis/library/gmail.googleapis.com).
3. Open [Google Auth Platform](https://console.cloud.google.com/auth/overview). If prompted, choose **Get started**. Enter the app name, support email, audience, and contact details.
4. For an External project in **Testing**, open **Audience**. Under **Test users**, choose **Add users**. Add each Gmail address you plan to connect and save the list.
5. Under **Data Access**, choose **Add or remove scopes**. Select [`https://www.googleapis.com/auth/gmail.modify`](https://developers.google.com/workspace/gmail/api/auth/scopes) and save the change.

## Add the client to your build

Keep the downloaded JSON file private. The build script copies it into `Mailcat.app`. Git ignores `Config/google-client.json` and `dist/`, but you should also keep the configured app out of public releases.

1. Under **Clients**, choose **Create client**.
2. Select **Desktop app** as the application type. Name the client and choose **Create**.
3. Download the JSON file. Rename it to `google-client.json` and place it in the repository's `Config` folder.
4. Quit any running copy of Mailcat. [Return to step 3 of the build instructions](../README.md#build-from-source) to build and open the app.

Choose **Sign in with Google**. After Google returns you to Mailcat, your email address appears in the sidebar. Mailcat waits for you to choose **Scan mail**.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| **Google sign-in unavailable** | Check the path `Config/google-client.json` and the **Desktop app** client type. Rebuild after adding or replacing the file. |
| Google blocks a second account | Check the project's [audience and test users](https://support.google.com/cloud/answer/15549945?hl=en). For a Personal project, create a separate External project. |
| Google warns about an unverified app | Check that you recognize the project and requested permission before you continue. A Workspace administrator can restrict Gmail access. |
| The browser cannot return to Mailcat | Keep Mailcat open during sign-in. Google's [desktop sign-in flow](https://developers.google.com/identity/protocols/oauth2/native-app) uses a temporary port on `127.0.0.1` on your Mac. |
| Mailcat asks you to sign in again | Quitting clears the session. For an External project in Testing, [Google also expires test access after seven days](https://support.google.com/cloud/answer/15549945?hl=en). |

### Upgrading from Mail Sorter

Mailcat uses the existing `Mail Sorter/Review` and `Mail Sorter/Keep` labels. It also reads your rules from the original `MailSorter` settings folder.

Current builds do not use Keychain or ask for your Mac login password. If an older build stored a token, Mailcat leaves that item untouched. You can find it in Keychain Access by searching for `local.mail-sorter.gmail-refresh`.
