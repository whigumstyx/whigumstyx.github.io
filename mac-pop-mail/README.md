# Mac POP Mail

A simple native **macOS** email client (Swift / SwiftUI) with **POP3 or IMAP receive** and **SMTP send**. Built for Gideon — local folders, Keychain passwords, no cloud sync.

## Requirements

- A Mac
- [Xcode](https://developer.apple.com/xcode/) 15+ (macOS 14+ deployment target)
- A mail account that supports POP3 and/or IMAP, plus SMTP (host, port, TLS, username, password)

## Open and run

1. Download a **fresh** zip of the branch (don’t reuse an old unzip):
   - https://github.com/whigumstyx/whigumstyx.github.io/archive/refs/heads/cursor/mac-pop-mail-f1c4.zip
2. Unzip, then open **`mac-pop-mail/MacPopMail.xcodeproj`** (not an older copy on Desktop/Downloads).
3. Confirm `mac-pop-mail/VERSION.txt` says `MailComposeView-v3` (there should be **no** `ComposeView.swift`).
4. Select scheme **MacPopMail** → **My Mac**.
5. **Product → Clean Build Folder**, then **Run** (⌘R).

First launch may ask you to pick a Team under **Signing & Capabilities** if Xcode needs automatic signing for your Mac.

### If Xcode says `Invalid redeclaration of 'body'`

You are still on the **first** zip. Open `FIX_IF_BODY_ERROR.txt` in this folder for a 30-second in-Xcode edit, or delete the old folder and download again.

## Configure an account

1. In the app, click **Settings** (gear), or use **Mac POP Mail → Settings…**.
2. Fill in:
   - **Display name** and **Email address**
   - **Username** (often the full email address)
   - **Password** — stored only in the **macOS Keychain** (never written into the git repo)
   - **Receive protocol:** **POP3** or **IMAP** (segmented control)
     - POP3: host / port / TLS (common: `995` + TLS)
     - IMAP: host / port / TLS (common: `993` + TLS) — fetches **Inbox** into the local Inbox
   - **SMTP** host / port / TLS for sending (common: `465` + TLS)
3. Click **Save**.
4. Click **Check Mail** (or **Mailbox → Check Mail**, ⇧⌘R) to download into **Inbox**.
5. Use **Compose** to send via SMTP.

Account settings (non-secret) live in:

`~/Library/Application Support/MacPopMail/account.json`

Messages are stored as:

`~/Library/Application Support/MacPopMail/messages.json`

## What works

| Feature | Status |
| --- | --- |
| Sidebar folders: Inbox, Sent, Drafts, Trash | Implemented (local) |
| Message list + reading pane | Implemented |
| Compose / reply / save draft / send | Implemented |
| Receive protocol picker: POP3 or IMAP | Implemented |
| POP3 download (USER/PASS, UIDL, RETR; leaves mail on server) | Implemented |
| IMAP download (LOGIN, SELECT INBOX, UID SEARCH/FETCH; leaves mail on server) | Implemented (Inbox only) |
| SMTP send (EHLO + AUTH LOGIN + DATA) over direct TLS or plain TCP | Implemented |
| Account settings UI | Implemented |
| Password in Keychain | Implemented |
| Local on-disk mail storage | Implemented |

## Limitations / stubs

- **IMAP is Inbox-only** — no server folder tree sync; Sent/Drafts/Trash stay local.
- **No OAuth / Modern Auth** — login is username + password only. **Microsoft 365 / Outlook.com** usually return `NO Basic authentication is disabled` and will not work until OAuth is added (use Thunderbird or Apple Mail for those accounts today, or an app password if your provider still offers one).
- **No STARTTLS upgrade** on ports 587/143 — use **direct TLS** (465 / 993 / 995) or plain (lab only).
- **MIME** parsing is basic (headers + plain-ish body). Complex multipart/HTML mail may look rough.
- **Attachments** are not handled.
- **No delete-on-server** after download (UID / UIDL avoids re-import).
- **Single account** only.
- App icon is a placeholder asset catalog (system default icon is fine).

## Settings text fields (macOS note)

Account Settings uses flat `@State` strings and `.textFieldStyle(.roundedBorder)` fields (not nested `$settings.property` bindings inside a `Form`/`NavigationStack` sheet). That avoids a common macOS SwiftUI issue where settings fields look editable but ignore typing when shown over a `NavigationSplitView`.

## Security notes

- Do **not** commit passwords, `.env` files, or Keychain exports.
- `.gitignore` excludes common secret patterns.
- Sandbox is on with **outgoing network** only.

## Layout

```
mac-pop-mail/
  README.md
  MacPopMail.xcodeproj/
  MacPopMail/
    MacPopMailApp.swift
    ContentView.swift
    Models/
    Services/   # Keychain, disk store, POP3, IMAP, SMTP
    Views/
```

This folder lives at the top level of `whigumstyx.github.io` on purpose — it is **not** inside `gails-age-of-alchemy`.
