# Mac POP Mail

A simple native **macOS** email client (Swift / SwiftUI) with **POP3 receive** and **SMTP send**. Built for Gideon — local folders, Keychain passwords, no cloud sync.

## Requirements

- A Mac
- [Xcode](https://developer.apple.com/xcode/) 15+ (macOS 14+ deployment target)
- A mail account that supports POP3 + SMTP (with host, port, TLS, username, password)

## Open and run

1. Clone or open this repository (`whigumstyx/whigumstyx.github.io`).
2. In Finder or Terminal, go to the `mac-pop-mail/` folder.
3. Double-click **`MacPopMail.xcodeproj`** (or `open MacPopMail.xcodeproj`).
4. Select the **MacPopMail** scheme and **My Mac** as the run destination.
5. Press **Run** (⌘R).

First launch may ask you to pick a Team under **Signing & Capabilities** if Xcode needs automatic signing for your Mac.

## Configure a POP account

1. In the app, click **Settings** (gear), or use **Mac POP Mail → Settings…**.
2. Fill in:
   - **Display name** and **Email address**
   - **Username** (often the full email address)
   - **Password** — stored only in the **macOS Keychain** (never written into the git repo)
   - **POP3** host / port / TLS (common: port `995` + TLS)
   - **SMTP** host / port / TLS (common: port `465` + TLS, or `587` — see notes below)
3. Click **Save**.
4. Click **Check Mail** (or **Mailbox → Check Mail**, ⇧⌘R) to download into **Inbox**.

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
| POP3 download (USER/PASS, UIDL, RETR; leaves mail on server) | Implemented |
| SMTP send (EHLO + AUTH LOGIN + DATA) over direct TLS or plain TCP | Implemented |
| Account settings UI | Implemented |
| Password in Keychain | Implemented |
| Local on-disk mail storage | Implemented |

## Limitations / stubs

- **No IMAP** — receive is POP3 only.
- **No STARTTLS upgrade** on port 587 — use **direct TLS** (e.g. 465/995) or plain (lab only). Many providers work with 465 + TLS for SMTP and 995 + TLS for POP3.
- **MIME** parsing is basic (headers + plain-ish body). Complex multipart/HTML mail may look rough.
- **Attachments** are not handled.
- **No delete-on-server** after POP download (messages stay on the POP server; UIDL avoids re-import).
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
    Services/   # Keychain, disk store, POP3, SMTP
    Views/
```

This folder lives at the top level of `whigumstyx.github.io` on purpose — it is **not** inside `gails-age-of-alchemy`.
