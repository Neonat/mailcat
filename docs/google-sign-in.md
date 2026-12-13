# Google sign-in for Mailcat

If you have the configured Mac app, choose **Sign in with Google**, finish in your browser and [start your first scan](../README.md#review-mail). You don’t need a Cloud project. During private testing, only invited Google accounts can sign in.

The setup steps below are for people who [build a development copy from source](../README.md#build-from-source). For a distribution build, see the [release guide](release.md).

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
| **Google sign-in unavailable** | For a configured app, get a complete copy from the maintainer. For a source build, check `Config/google-client.json` and the **Desktop app** client type, then rebuild. |
| Google blocks an account | Use an invited address during private testing. If you built from source, check your project’s [audience and test users](https://support.google.com/cloud/answer/15549945?hl=en). |
| Google warns about an unverified app | Check that you recognize the project and requested permission before you continue. A Workspace administrator can restrict Gmail access. |
| The browser cannot return to Mailcat | Keep the same copy of Mailcat open during sign-in. The configured app uses a macOS sign-in session. Only the development build uses a temporary port on `127.0.0.1`. |
| Mailcat asks you to sign in again | Quitting clears the session. For an External project in Testing, [Google also expires test access after seven days](https://support.google.com/cloud/answer/15549945?hl=en). |

### Upgrading from Mail Sorter

Mailcat uses the existing `Mail Sorter/Review` and `Mail Sorter/Keep` labels. It also reads your rules from the original `MailSorter` settings folder.

Current builds do not use Keychain or ask for your Mac login password. If an older build stored a token, Mailcat leaves that item untouched. You can find it in Keychain Access by searching for `local.mail-sorter.gmail-refresh`.
