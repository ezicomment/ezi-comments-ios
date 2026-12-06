# Changelog

## 1.1.0 - 2026-12-07

- Sign in with Google: when the server offers it, the sign-in step shows "Continue with
  Google" above the emailed code. Google opens in the system browser
  (`ASWebAuthenticationSession`) and returns to the app on a scheme derived from the bundle
  id; the host app needs no URL type. Servers without Google, or older servers, keep the
  emailed code only.

- A comment or thread by a deleted account shows "Deleted user" in muted text with a
  struck-through person avatar instead of initials; screen readers read "Deleted user".
  Responses from servers without the field read as not deleted.
- Someone who left the workspace shows a "Former member" label after their name in thread
  rows, comments and the pin label ("Jane Doe (former member)" for screen readers). A comment
  an admin hid shows as a locked "Hidden by an admin" row, and the approval reset the service
  writes when an approver leaves shows as a centred line without an avatar. Responses from
  servers without these fields show none of them.

## 1.0.0 - 2026-12-04

First public release, under the MIT license.

- Reviewers open review mode on any screen, place a pin or draw a region on a frozen
  screenshot, sign in with an email code and post a comment.
- Threads appear in the Ezi Comments dashboard and over MCP with the screenshot, the screen id
  and the device details.
- Redaction of sensitive views and per-screen opt-out of screenshots.
