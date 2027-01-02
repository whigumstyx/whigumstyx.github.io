import Foundation

extension Notification.Name {
    /// Posted from the menu bar Send command; ContentView opens the composer.
    static let dagoMailSend = Notification.Name("com.whigumstyx.MacPopMail.send")
    /// Browser: clear back/forward navigation history (keeps open tabs / current pages).
    static let dagoMailClearBrowserHistory = Notification.Name("com.whigumstyx.MacPopMail.clearBrowserHistory")
    /// Browser: clear WKWebView HTTP disk/memory caches.
    static let dagoMailClearBrowserCache = Notification.Name("com.whigumstyx.MacPopMail.clearBrowserCache")
    /// Browser: open the find-on-page bar and focus it.
    static let dagoDeskBrowserFind = Notification.Name("com.whigumstyx.DagoDesk.browserFind")
    /// Browser: close the find-on-page bar and clear highlights.
    static let dagoDeskBrowserFindClose = Notification.Name("com.whigumstyx.DagoDesk.browserFindClose")
    /// Browser: show the favorites bar after Import Favorites.
    static let dagoDeskShowBrowserFavorites = Notification.Name("com.whigumstyx.DagoDesk.showBrowserFavorites")
    /// Mailbox → Import Messages… (Apple Mail .eml/.emlx/.mbox and folders).
    static let dagoMailImportMail = Notification.Name("com.whigumstyx.MacPopMail.importMail")
    /// Open Settings (sheet). Optional `userInfo["tab"]` raw value selects a settings sidebar tab.
    /// Optional `userInfo["accountID"]` UUID string opens that account on the Accounts tab.
    static let dagoMailOpenSettingsTab = Notification.Name("com.whigumstyx.MacPopMail.openSettingsTab")
    /// Open a URL in the built-in Browser workspace as a new page tab and switch to it.
    /// `userInfo["url"]` should be a `String` or `URL`.
    static let dagoMailOpenBrowserURL = Notification.Name("com.whigumstyx.MacPopMail.openBrowserURL")
    /// Switch to the Map workspace. Optional `userInfo["address"]` string is geocoded by MapSessionController
    /// before or when this is posted (ContentView only flips the tab).
    static let dagoMailOpenMapAddress = Notification.Name("com.whigumstyx.MacPopMail.openMapAddress")
    /// Switch to the Address Book and show the contact SavedAddressStore is holding.
    static let dagoDeskOpenContact = Notification.Name("com.whigumstyx.MacPopMail.openContact")
    /// Switch to the Calendar workspace after importing an invite / `.ics` file.
    static let dagoMailOpenCalendar = Notification.Name("com.whigumstyx.MacPopMail.openCalendar")
    /// Switch to the PDF workspace after a PDF is opened from mail, the Browser, or a link.
    static let dagoMailOpenPDF = Notification.Name("com.whigumstyx.MacPopMail.openPDF")
    /// Delete key on the PDF tab asks to delete the current page.
    static let dagoMailPDFDeletePage = Notification.Name("com.whigumstyx.MacPopMail.pdfDeletePage")
    /// Switch to the Documents workspace after a word-processor or spreadsheet file is opened.
    static let dagoMailOpenDocuments = Notification.Name("com.whigumstyx.MacPopMail.openDocuments")
    /// Mailbox / Calendar → Import Calendar… (`.ics` / `.ical` / `.vcs` files).
    static let dagoMailImportCalendar = Notification.Name("com.whigumstyx.MacPopMail.importCalendar")
    /// Audio export asked to place a copy on a Video Editor channel.
    static let dagoMailOpenVideoEditor = Notification.Name("com.whigumstyx.MacPopMail.openVideoEditor")
    /// Switch to the Audio workspace after an audio file is opened there.
    static let dagoMailOpenAudioEditor = Notification.Name("com.whigumstyx.MacPopMail.openAudioEditor")
    /// A Download page file landed in the audio or video folder.
    static let dagoDeskMediaDownloadsChanged = Notification.Name("com.whigumstyx.DagoDesk.mediaDownloadsChanged")
    /// A Files column opened a Windows XP disk image. `object` is the file URL.
    static let windowsXPInstallImageChosen = Notification.Name("com.whigumstyx.DagoDesk.windowsXPInstallImageChosen")
    /// A Files column opened an Ubuntu install image. `object` is the file URL.
    static let ubuntuInstallImageChosen = Notification.Name("com.whigumstyx.DagoDesk.ubuntuInstallImageChosen")
    /// MailStore finished loading or persisting messages. `userInfo["unreadInbox"]` is an `Int`.
    static let dagoMailUnreadInboxCountDidChange = Notification.Name(
        "com.whigumstyx.MacPopMail.unreadInboxCountDidChange"
    )
}
