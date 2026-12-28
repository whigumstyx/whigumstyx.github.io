# DagoDesk

Selected text is highlighted in blue, the highlighted letters are white, and the highlight has rounded corners.

Search fields have a little x on the right. Click the x to clear that field.

A native **macOS** desktop app (Swift / SwiftUI) for mail and the rest of the desk, with:

- **Password** accounts: POP3 or IMAP receive + SMTP send (TLS or STARTTLS)
- **Microsoft 365 / Outlook**: OAuth sign-in + Microsoft Graph (Inbox + send)
- **Yahoo Mail**: browser OAuth (IMAP/SMTP XOAUTH2) or app password + one-click defaults
- **Proton Mail**: via [Proton Mail Bridge](https://proton.me/mail/bridge) (local IMAP/SMTP + Bridge password)

OAuth redirect stays `macpopmail://auth` (do not change this in Azure).

## Requirements

- A Mac
- [Xcode](https://developer.apple.com/xcode/) 15+ (macOS 14+)
- For Microsoft mail: a free [Azure app registration](#microsoft-365--outlook-setup) (public client)

## Open and run

1. Download and unzip the latest build:
   - Preferred: https://github.com/whigumstyx/whigumstyx.github.io/releases/download/dagodesk-v378/DagoDesk-v378.zip
   - Fallback (full repo): https://github.com/whigumstyx/whigumstyx.github.io/archive/refs/tags/DagoDesk.zip
2. Open **`DagoDesk/DagoDesk.xcodeproj`**
3. Confirm `VERSION.txt` says `dagodesk-v378-desk`
4. Scheme **DagoDesk** → **My Mac** → **Product → Clean Build Folder**, then **⌘R** (ad-hoc signed for local runs)

**Selection:** Clicking a top tab or a Browser page tab selects it on mouse-down, including while the tab can still be dragged. After the opening workspace is on screen, the other top tabs are prepared so opening one shows that page. A top tab that is already prepared appears with the selected tab. The Browser loads the selected page first, then loads the other page tabs one at a time, so opening a page tab can show a page that is already there. Already-read mail stays selected without rewriting the mailbox, and a page that has been opened stays loaded.

**PDF:** The PDF top tab opens a PDF. Blue tabs, in the same shape as the Browser tabs, show each open PDF. **Add New Document** opens a blank PDF in a new tab. and you can highlight, underline, or strike selected text, add text or a note, draw, fill form fields, rotate or delete a page, and save the edited file. **Image** places a picture on the page. Drag the picture to move it, drag an edge or a corner to resize it, and drag the handle above it to rotate it. Right-click a picture for Cut, Copy, Paste, Delete, Crop, Edit with External Tool, Replace, Compress, Protect, Save, Anchor, Wrap, Align Objects, Arrange, Rotate or Flip, Insert Caption, and Properties. Select a picture and press Delete or Forward Delete to remove it. The Save area shows the folder you are in. **Save** writes the PDF into that folder. **Save As…** chooses another place. The page up and page down buttons are taller than the other buttons on that bar. Drag a note to move it. Click a note or text mark to edit its words. When a note is written, a dark **Add a note** box opens at the bottom of the page. Type the note in that box, or use the microphone to dictate it. Return saves the note. A page sidebar shows each page. Drag the line between the page sidebar and the PDF to make the sidebar wider or narrower, or close it and open it again. Click a thumbnail to open that page, and drag a thumbnail to move the page. Right-click a page, or press Delete, to delete that page. Drag PDF files into the page sidebar to open them, or to add their pages to the open PDF. Drag a page, or the PDF, out of the sidebar to save a copy. A PDF opened from a mail attachment, a link, or the Browser opens in this PDF section. **Export** saves the PDF text as a Word document or a spreadsheet and opens that file in Documents. Click a mail attachment to open it. A document or spreadsheet attachment opens in Documents.

**Documents:** The Documents top tab has **Word** and **Spreadsheet** sub tabs. Those tabs are a little larger than the document tabs below them, still smaller than the top tabs, and outlined in white. Right-click a Word or Spreadsheet tab and choose **Rename…** to change its name, or **Reset Name** to restore the original. Under those, blue tabs show each open document or spreadsheet. **Add New Document** opens a new document on Word, or a new spreadsheet on Spreadsheet. Word opens text and word-processor files, including txt, md, rtf, html, doc, docx, and odt. Spreadsheet opens csv, tsv, xlsx, xlsm, ods, and other sheet files. Word is a rich-text editor, and Spreadsheet is a cell grid with formulas. The Word toolbar and the Spreadsheet toolbar each have a **Note** button. Click Note, and a dark **Add a note** box opens. Type the note in that box, or use the microphone to dictate it. Return saves the note. A Word note stays with the document, and a Spreadsheet note stays on the selected cell. A red corner marks a spreadsheet cell that has a note. Click that corner to open the note again. The Word toolbar has a table button. Click it to open a table grid. Moving right or down highlights every cell from the upper left through the row and column under the pointer, and the label shows the size, such as 4 x 3. Click the highlighted size to insert that table. More Options lets you type the number of columns and rows. The Word page and the Spreadsheet grid have a white background, and the page corners are rounded a little. A new PDF page also has slightly rounded corners. Each editor has **New** and **Save**. Right-click a button bar and choose **Customize Buttons…** to show, hide, or reorder its buttons. Click a toolbar button to use it. Drag a button on the bar, or in that customize list, to change the order. The right-click menus stay in place. **Reset Buttons** restores the original set. Those file buttons, and the same kind of buttons on the other top tabs, are blue with a thick border, the label is a lighter blue than the border, and the button background highlights when the pointer is over them. This includes Open, Save, Save As, Export, the PDF page and zoom buttons, Fit, and Folder. The Save area shows the folder you are in. **Save** writes the document or spreadsheet into that folder. **Save As…** chooses another place and the file type. Word can save Rich Text, plain text, Markdown, HTML, Word, or OpenDocument. Spreadsheet can save a DagoDesk sheet, CSV, tab-separated text, or Excel. Click a spreadsheet cell to select it. A little blue dot sits on the bottom-right corner of the selection. Highlighted cells use a single-thickness line. A shared edge between two highlighted cells is drawn once. Drag that dot, and the cells dragged over become selected. Drag the selected cells to a new place, and the selection moves so it starts at that cell. Delete or Forward Delete clears the selected cell. Type to replace the cell, or double-click the cell or press F2 to edit the text already in it. Click the formula bar to type in it. Text typed in a cell shows in the formula bar, and text typed in the formula bar shows in the cell. The formula bar text is black in every appearance. The formula bar starts with a white **f(x)**. Open that menu to insert Sum, Average, Min, Max, Count, CountA, Product, Stdev, StdevP, Var, or VarP. While a formula is being written, each referenced cell or range is outlined in its own color, and that reference uses the same color in the formula bar. Click another cell, row, or column to add it to the formula. Arrow keys move to another cell, and that cell can take typing right away. Command-C, Command-X, and Command-V copy, cut, and paste the selected cells. Pasting a block of cells adds rows or columns when the block runs past the edge of the grid. Command-Z undoes a spreadsheet change, and Command-Shift-Z redoes it. Switching or closing a Word document or spreadsheet clears that editor’s undo, so Undo does not act on a text view that is already gone. A function can use one cell, a range, or several cells separated by commas, such as SUM(A1), SUM(A1:A4), or SUM(A1,B2). Click a row number to select that row, or a column letter to select that column. Drag across row numbers to select those rows. Drag the selected rows onto another cell to move them so they start at that cell. A cell selection made with the blue dot can be dragged the same way. With a row selected, Delete or Forward Delete removes that row. With several rows selected, those keys remove the selected rows. Drag the edge of a row number or a column letter to change the row height or the column width. Moving the active cell past the last row adds a row, and moving past the last column adds a column. The new cell stays in view. The new columns stay lined up with the column letters. **Text color** and **Highlight** change the selected text in Word, or the selected cell in Spreadsheet. Each editor has a toolbar for editing, saving, and **Save as PDF**. The Word toolbar has a top row for file, clipboard, undo, find, spelling, and insert commands, and a second row for style, font, size, bold, italic, underline, superscript, subscript, text color, highlight, alignment, lists, indent, and line spacing. The Spreadsheet toolbar uses the same two-row layout as Word. The top row has file, clipboard, undo, find, zoom, and row and column commands. The second row starts the same way as Word: style, font, size, bold, italic, underline, superscript, subscript, clear formatting, text color, highlight, and alignment. Number formats and borders follow those shared controls. Save as PDF writes the PDF and opens it in the PDF viewer. **Export** on Word, Spreadsheet, and PDF saves a copy for one of the other two and opens that copy there. The Files column on the right lists the compatible documents and spreadsheets in the folder you choose, on both Word and Spreadsheet. Under each file name, one line shows the file type, file size, created date, and updated date. Files in subfolders are left out. A file highlights when the pointer is over it. Rows in the other sidebars highlight the same way when the pointer is over them. Rows in the other sidebars highlight the same way when the pointer is over them. The Spreadsheet grid starts at the left of its area. White padding sits below the last row and after the last column. Sheet tabs under the grid use the same folder shape and white outline as the Word and Spreadsheet tabs. Click a sheet tab to open that sheet, use **Add Sheet** to add another, and right-click a sheet tab to rename it. Word and Spreadsheet toolbar buttons are a little larger, and they highlight when the pointer is over them. Word and Spreadsheet can show images. Drag an image to move it, and drag the handle above it to rotate it. In Word, point at a corner of the image until a 45-degree arrow appears, then drag to resize it. That resize keeps the image’s size ratio. In Spreadsheet, drag an edge or a corner to resize it. Select an image and press Delete or Forward Delete to remove it, or right-click the image and choose Delete. Right-click an image for Cut, Copy, Paste, Delete, Crop, Edit with External Tool, Replace, Compress, Protect, Save, Anchor, Wrap, Align Objects, Arrange, Rotate or Flip, Insert Caption, and Properties. Double-click a file to open it, or drag a file out of the column. A document or spreadsheet opened from mail opens on this tab.

**Stocks:** The Stocks top tab lets you enter tickers. Each ticker gets its own tab. Each graph has a Daily tab for that day’s performance while the market is open, and a Year tab for past performance from the current date back to a year ago. Hovering over a graph shows a light ball on the line and the price and time at that point. The graph labels price in the stock’s currency and labels the time axis as Time or Date. On a day the stock market is open, the charts update every hour. A sector comparison shows each stock against the average move in its sector.

**Address dropdown:** The Browser recent-URL list opens below the address field and leaves the URL visible. Create New Tab focuses the URL and leaves the list closed, so the tab row stays visible. Click the URL field or start typing to open the list.

**Conversations:** Threads with more than one message show a blue count and arrow inside a rounded rectangle whose outer border is half transparent; click it to expand or collapse the sub-messages in the list.

Drag messages onto sidebar folders to move them. Use the **Flag** menu in the menu bar, or the toolbar **Flag** control (Orange/Red/Purple/Blue/Yellow/Green/Gray, Clear Flag, Toggle Flag). Unread Inbox messages show a blue dot.

**Folders:** Each mail account in the sidebar lists its own Inbox, Sent, Drafts, Spam, and Trash under the account name, with the account name above that account’s Inbox. Each account’s Inbox, Sent, Drafts, Spam, and Trash show only that account’s mail and unread count. Clicking the account name shows that account’s Inbox, the same as clicking Inbox. Double-click the account name to open Settings on the Accounts tab for that account. Create custom folders under **Folders → New Folder…** (right-click a folder for rename, subfolder, or delete). Collapse or expand **Mailboxes**, an account, and **Folders** with the chevrons; nested folders expand the same way. Hovering a mail folder shows a blue highlight the same size as the lighter background on the clicked folder.

**Settings:** Uses a left tab list — **DagoDesk display** (theme, fonts, sizes), Email signatures, Address book, Blocked senders, Calendars, Browser, **Saved websites**, **Accounts** (add/edit/remove; Get Mail checks all), Sign-in method, plus Microsoft or Identity / Receive / SMTP for the account you’re editing. **Save** stores the account and leaves Settings open. **Close** closes Settings.

**Themes:** Settings or **View** menu (alphabetical): **Italian** (app default; black; ~4px green / white / red accents; green mailbox icons; inbox sender green + preview red), **MacMail** (stock macOS; selected row `#3d6db2`), or **TRON** (weather-page look: near-black panels, cyan hairlines, cyan toolbar icons, cyan / soft-cyan / orange column edges; cyan mailbox icons; inbox sender cyan + preview white). Top workspace tabs use the same overlapping folder-card shape as Browser page tabs. Each tab has padding around its icon and label, and the leftmost tab sits a little in from the left edge of the window. Each tab overlaps the tab on its right, including when the tab on the right is active. A shadow under the right side of each tab makes that overlap visible. The same shadow is on the Browser tabs, the Weather, Games, and Messages tabs, the stock tabs, and the Messages editor tabs. The active top tab has a tinted background in the Inbox icon color and a white icon; drag a tab to rearrange (order is remembered); font and size are under Settings → **DagoDesk display** (and the mailbox sidebar **Fonts** panel). Right-click a top tab for **Rename…** (and **Reset Name** after a custom label), **Active Tab Color…**, and **Inactive Tab Color…**. Those color choices open a palette of standard colors and pastel colors, and they change only the tab that was right-clicked. **Default** restores that tab’s theme color, and **Reset Tab Colors** clears that tab’s custom colors. Drag a Browser **favorite** or **page tab** onto the top tab bar to pin that site as its own top tab (like Map); right-click a pinned website tab to rename or remove it.

**Map:** Opens on **Reno, NV** (metro zoom). Highlighting address text in an email does **not** open Map by itself — use the right-click menu. Right-click a selected **address** or **phone number** for **Search for Company Website** (DuckDuckGo) and **Show on Map** / **Find Address on Map**. Right-click a **website** for **Open Website**, **Save Website…**, and **Find on Map**. Contact postal addresses and Apple/Google Maps links still open Map directly.

**Saved websites:** Settings → **Saved websites** shows the save folder location and chooses format (Web Archive or HTML). Right-click a Browser page, page tab, or favorite (or a website selection in mail) → **Save Website…** writes each page into its own subfolder named after the page. The Browser **Saved websites** pop-out column lists copies (sort by name or date) with **Open page** (opens a local tab on the **right** side of the top Browser tab row, above the regular tabs; the tab icon stays green) and Reveal / Remove. Removing a saved website also closes any Browser tab opened from it. Regular Browser tabs have a blue outline. Saved-page tabs have a green outline. The outline follows the sides and top of each tab and leaves the bottom edge open. The Browser tabs have no line underneath them. Browser tabs have a more transparent fill, and the active tab keeps a slightly thicker outline.

**Right column:** Email, Address Book, Calendar, and Browser show the trailing pop-out with **Weather**, **Games**, and **Messages**. Those three use the same folder-tab shape as the Browser, with white outlines. The Weather tab graphic has a light grey cloud and a yellow-orange sun. The Games tab graphic is orange. The Messages tab graphic is blue. The tab text uses the right-column font and size. The active tab has the same more transparent fill as an active Browser tab. The Browser **Go** control is a blue button with a thick border, and the button background highlights when the pointer is over it. The Browser also has a **Saved websites** column. Each side column has a larger arrow to open it and an arrow to close it. The arrow points the way the column opens, and flips when the column opens the other way. The collapsed **Saved** name lines up with the collapsed Weather, Games, and Messages name. Right-click a right sidebar bar and choose **Rename…** to change its name, or **Reset Name** to restore the original. Choose **Font** on that menu to set the family and size of the column text. Right-click the Documents **Files** column for the same **Font** menu. The column name looks pressed into the bar. **Fonts** at the bottom of an open right sidebar, and Settings → **DagoDesk display**, set the right-sidebar font and size. The rightmost sidebar overlaps the sidebar to its left, and the sidebar beside the page overlaps the page. Small blue and white lights, a little narrower than the family-tree lights, pulse and travel around the borders of those sidebars with a fading tail. Messages lists conversations already on this Mac. A picture in a conversation is shown in the thread. Drag the picture to move it, drag an edge or a corner to resize it, and drag the handle above it to rotate it. Right-click the picture for the same image menu as Word, Spreadsheet, and PDF. Right-click a conversation in the Messages list and choose **Create New Contact…** or **Add to Contact…**. Create New Contact saves that phone number or email as a new contact, and a name can be typed on that sheet. Add to Contact puts the number or email on a contact already in the address book. A conversation connected to a contact shows that contact’s name in place of the phone number, and the contact photo. A conversation with no photo shows the default avatar. Open a conversation to read it, and the thread opens at the most recent text. A search bar sits to the right of the conversation name. Type in it to show the messages that contain that text. A little x on the right of the search bar clears the search. Drag the border above the reply editor to make the editor taller or shorter. The editor can grow until its top edge is halfway up the Messages page. The reply editor has Browser-style tabs for Emoji, Giphy, Files, Photo, and Link. Those tabs sit in one row, and the text stays visible below them. Paste a Giphy link to attach a GIF. Drop files onto the editor to send them with Messages. The right side columns ease open and closed. The columns keep the width you set while the window is wide enough. When the window is narrowed, the columns shrink so the left and right edges of the window stay visible. An incoming text from someone in the address book shows that contact’s avatar to the left of the message. If the sidebar says it cannot open Messages history, click **Choose Messages History…** and select the Messages folder, or grant Full Disk Access. Allow DagoDesk to control Messages so replies can send. SMS replies also need Text Message Forwarding on the iPhone.

**Altirra:** The **Altirra** top tab has **Atari** and **Nintendo** sub tabs, in the same overlapping folder-tab shape as the Browser. Those tab names are two sizes larger than the Browser tabs. Small white lights pulse and travel around the outer edge of those tabs. The Atari tab runs the AltirraSDL WebAssembly build of the Altirra Atari emulator and boots an Atari 800XL. The Atari picture starts flat. **CRT**, **Close Game**, **Reload**, and **Full Screen** on the Atari bar are blue buttons with a thick border, and the button background highlights when the pointer is over it. **Full Screen** fills the screen with the Atari emulator. **Exit Full Screen** returns to the Atari bar and the games list. **CRT** turns the rounded CRT look on or off, and that choice is kept the next time the app opens. Drop a disk, cartridge, cassette, or program onto the emulator screen to open it, or use the upload area above the screen to choose one. DagoDesk reads the file contents, so a game still opens if the name uses an unusual extension. A `.a8t` file is a cheat file, not the game. Arrow keys move the joystick, Space is the fire button, and P pauses or resumes the emulator. A Bluetooth or USB game controller works on both Atari and Nintendo once it is connected to the Mac. **Controller** on either bar shows the connected controller and maps each game button to a gamepad button. Choose a gamepad button from the list, or click **Set** and press that button on the controller. The left stick also moves unless that option is turned off. Each emulator keeps its own button mapping. The Atari and Nintendo buttons stay clickable after a game has been dragged. START, SELECT, and OPTION on the emulator bar stay pressed while the button is held, and a quick click lasts long enough for the Atari to notice. RESET asks before it restarts the machine. **Close Game** removes the cartridge, disk, and cassette and returns to the Atari start screen. The Altirra title, upload text, emulator menus, and emulator screen sit in from the left edge of the window. The Altirra menu bar text is two font sizes larger. The header line with Altirra, Atari 800XL, and the key hints is 4 sizes larger. The Atari sidebar chooses a local games folder and lists the games in it, including games in subfolders. The sidebar shows that folder’s path, and each folder in the path opens in Finder. Search games filters that list by name or folder. Rest the pointer on a game to see its full name. Double-click a game, or drag it from the games list or a Finder window onto the emulator, to open it. AltirraSDL is GPL-2.0; the license and source notice are in `Resources/Altirra`.

**Nintendo:** The **Nintendo** sub tab runs the JSNES emulator. Drop a Nintendo ROM from any local folder onto the screen, or use the upload area above the screen to choose one. DagoDesk opens a file whose contents start with the Nintendo ROM header, even if the name is not `.nes`. Arrow keys move, X is A, Z is B, Enter is Start, Right Ctrl is Select, and P pauses or resumes. **Close Game**, **Reload**, and **Full Screen** on the Nintendo bar are blue buttons with a thick border, and the button background highlights when the pointer is over it. **Close Game** closes the ROM and returns to the Nintendo start screen. **Full Screen** fills the screen with the Nintendo emulator. **Exit Full Screen** returns to the Nintendo bar and the games list. The Nintendo picture fills the emulator screen. The Nintendo sidebar chooses a local games folder and lists the games in it, including games in subfolders. The sidebar shows that folder’s path, and each folder in the path opens in Finder. Search games filters that list by name or folder. Rest the pointer on a game to see its full name. Double-click a game, or drag it from the games list or a Finder window onto the emulator, to open it. Switching between Atari and Nintendo keeps each emulator where it was. JSNES is Apache-2.0; the license and source notice are in `Resources/NES`. Original Nintendo ROM images are not included.

**Workspace persistence:** After you open a top tab (Email, Address Book, Calendar, Browser, Video, Audio, Calculator, Map, Altirra, or a pinned website), switching away and back keeps that workspace in place — no reload/reset. Browser page tabs also keep open pages and show each site’s favicon when available.

**Links:** http(s) links clicked or opened from mail, Map search, Settings help, Games, Calculator, and pinned-website chrome open in the built-in **Browser** tab (mailto / tel / files still use the system).

**Video Editor:** Top **Video** tab — import clips into the Project Bin (button or **drag files from Finder**). Drag a Project Bin file onto the timeline to place it on its own channel. The empty timeline hint is 14 point text. Dragging a video or audio file that can go on the timeline drops it into the Project Bin and onto the timeline at the same time. Each Project Bin file that goes onto the timeline gets its own row/channel; those channels play together. An Audio Editor export can send a copy of the mix onto its own channel. Each channel has a name field and shows a resizable video, and each channel’s video is a layer in the preview — drag a layer to move it, and drag its corner to resize it. When one channel is active, the other channel’s video window stays visible at 50% opacity. Drag a clip along its channel row to change when it starts. Two clips on the same channel can overlap; drag the orange overlap handle to change the overlap width. Drag **Fade In** or **Fade Out** onto a clip, then drag the fade handle to change its length. Drag a clip onto another channel to place it there, or onto the line between channels to make a new channel for that clip. Drag either edge of a clip to shorten or lengthen it; the clip is trimmed, not sped up or slowed down. Then preview with play/scrub, split at the playhead, move a file’s channel up or down, delete clips, and **Export…** an MP4. Press **Space** to start or pause the Video player. The timeline header has font and size pickers. Use the magnifying-glass buttons to expand or contract the whole timeline. When the timeline is expanded past its window, drag the red playhead to either end and the timeline scrolls the opposite way. Transport play controls and the clock readout are double size; times use a seven-segment digital face. Inspired by editors like Kdenlive; built natively with AVFoundation (not Flatpak).

**Audio Editor:** Top **Audio** tab — Audacity-style multi-track waveforms. Each channel has a name field. Import audio (button or **drag files from Finder**). Importing a video uses only its audio track. Mute/solo tracks without stopping playback, scrub the playhead, split a waveform in place (a line marks the cut), and **Export…** an M4A mix. The export panel has **Send a copy to the Video Editor**, which adds the mix as its own Video channel. Drag a split section and drop it on the line that appears between rows, or above / below a row, to put that section on a new channel. Mute, Solo, the speaker icon, and the track time are larger; track times use a seven-segment digital face. Click the speaker icon to turn that channel off, then click it again to restore the previous volume. **Master** raises or lowers the gain of the whole mix at once. Drag a clip sideways on its row so two clips can overlap, and drag the orange overlap handle to change the overlap width. Drag **Fade In** or **Fade Out** onto a clip, then drag the fade handle to change its length. Transport play controls and the clock readout are double size. Press **Space** to start or pause the Audio player. Built natively with AVFoundation.

**Compose editor:** New Message / Reply / Forward use a rich-text editor with larger format buttons, one shared body font size, Bold/Italic/Underline/Strikethrough, Super/Subscript, lists, alignment, font family, **table** insert, and Advanced (color, highlight, link, clear formatting). Attachments show at the bottom of compose. Formatted mail sends as HTML (SMTP multipart/alternative or Microsoft Graph HTML).

**Drag & drop:** Multi-select messages (⌘/⇧ click), then drag from the **contact photo** onto a mailbox/folder in the sidebar (subject/preview is reserved for left-swipe actions). Drop Finder files (or drag attachment chips from a message) onto a compose window to attach them. Drag inbox messages onto a **New Message** window to attach them as `.eml`. Drop an image onto a contact avatar (Address Book detail, contact card, or Settings) to replace the photo, then pan/resize into the rounded square. On the **Video** tab, drop a timeline-ready media file from Finder to add it to the Project Bin and the timeline together. Drag a Project Bin file onto the timeline to add that file. On the **Audio** tab, drop audio files from Finder to import them. Dropping a video uses only its audio track. Delete key moves selected messages to Trash.

**Signatures:** Settings → **Email signatures** to create/edit named signatures and set a default. New Message (and reply/forward) has a **Signature** dropdown above the body.

**Import mail:** **Mailbox → Import Messages…** (⇧⌘I) opens files or folders from other mail apps. Supports Apple Mail **`.eml`**, **`.emlx`**, and **`.mbox`** exports (including Export Mailbox packages), plus generic `.eml` / `.mbox` from Thunderbird and similar. Messages go into the currently selected mailbox; duplicates (same Message-ID) are skipped.

**Address book & blocking:** The main **Address Book** workspace tab shows an Apple Contacts–style three-column view (lists, alphabetical roster, detail card). The lists include **Not From Email**, which shows every contact except those added from email, and **Not Companies**, which shows every contact except those with a company. A contact who already has a Messages conversation shows a **Message** link on the right of the row. That link opens a dialog with the Messages editor so you can send a message. Right-click a contact in the list and choose **Delete** to remove that contact. **Not From Email** shows an icon of three people. Drag a list in the Address Book sidebar onto another list to change the order. The order is remembered. Roster A–Z index letters are 2.5× the contact-name size with no section divider lines; selection uses the blue highlight only (no wash/tint behind the detail pane). Compose **To** autofills from the address book (learned when you send). Settings → **Address book** also edits contacts. Inbox rows show contact photos to the left of each message. Drag an image onto a contact avatar to replace it, then pan/resize into the rounded square before saving. Settings → **Blocked senders** blocks individual addresses or whole domains; matching mail is moved to **Trash** on download. Right-click an Inbox message and choose **Block Sender** to block that sender’s full email address or domain. Matching Inbox mail moves to Trash.

**Fonts:** Settings → **DagoDesk display** has DagoDesk text / Top tabs / Mailbox / Header / Reading / Calendar selected-date family + size (and theme). The DagoDesk text control sets the family and size of the large wordmark above the mailbox folders: Dag stays green, o stays white, and Desk stays red. The mailbox sidebar also has a collapsible **Fonts** panel for the same values. Calendar → Fonts includes **Selected date font** color; prev/next chevrons scale with that size. Every font-control header, including Color, uses the same font and size in the mailbox, Address Book, Calendar, right sidebars, and Settings.

**App icon:** Italian-flag silk with a soft Italy map under a frosted glass envelope. The artwork fills the icon area (`MacPopMail/Resources/AppIcon.icns`).

**Toolbar:** Workspace tabs sit across the top of the window. On the Mail tab, Get Mail, New Message, Reply, Reply All, Forward, Delete, Junk, Flag, Attachments, and Settings sit in a bar across the top of the mail area, under the workspace tabs. That bar is shown only while Mail is the active tab. The icons on that bar are a little larger. Search mail stays in the window toolbar. Each search field has a little x on the right that clears the field. Delete is red. The inbox column header shows the current folder name. Reading pane shows Thunderbird-style header: avatar, sender, subject, To, Reply-To (plus folder and time). Swipe left on inbox rows (mouse drag or two-finger trackpad swipe on the subject/preview, not the photo) to slide that one email and reveal circular Reply / Reply All / Forward / Delete. Only one row stays open. **Browser** has a favorites bar of folder tabs in the same shape and white outline as the Word and Spreadsheet tabs (drag a URL onto it, right-click Add to Favorites, copy icon beside the star copies the URL, star current page; Manage list/edit/reorder). The favorite that matches the open page uses the thicker outline. Each favorite star is blue. Page tabs (+ opens a blank tab at the right; × to close; **drag to rearrange**, and the tab moves into place while you drag it left or right; right-click **Pin Tab** / Unpin, Add to Favorites, Duplicate Tab, **Create Tab Group** — pinned tabs stay on the left and show a pin plus the site favicon, with no title text. Pinned tabs and the green saved-page tabs are a little taller than the regular tabs. A tab group shows a named chip before its tabs. Right-click another tab and choose **Add to Group** to put it in that group. Click the chip to hide or show the tabs in the group. Right-click the chip to rename or ungroup it), address bar, back/forward/reload/home (DuckDuckGo home; tabs + favorites remembered). Right-click the address bar and choose **Font** to set the family and size of the search text. Browser font sizes run from 11 to 20 pt in one-point steps, plus 22 pt. That right-click leaves the suggestion list closed. A left click or typing opens the list again. When the Browser saves a file, a download button appears on the right of that bar. Click it to see the current downloads, newest on top, and click a finished download to open it. Clear History / Clear Cache from the nav ⋯ menu, page/address context menus, **Browser** menu, or Settings → Browser. New blank tabs focus the address field for typing. A left click in the address bar opens a dropdown of recent searches, matching pages, and open tabs. Typing adds related DuckDuckGo searches, and the last row searches with DuckDuckGo. Clicking anywhere outside that dropdown closes it. The Browser menu, and the menu beside Go, has dropdowns labeled URL, Favorites, and Tabs for those fonts and sizes; the same controls are under Settings → Browser. Favorites start two sizes larger than the URL field and tabs. **Calculator** uses a photo of a TI-85 with clickable keys (2nd / ALPHA layers, Y=/WINDOW/ZOOM/TRACE/GRAPH soft keys, DEG/RAD MODE, WideMath-style scientific menus) — works offline.

**Calendar:** Click a day in Month view or the mini calendar to select it (mini month follows). Thunderbird-style layout — **New Event** button, calendars list, mini month (bottom of left column), upcoming-events filter/table, Day/Week/Multiweek/Month grid with week numbers, and a **Tasks** right pane. New Event form matches Thunderbird (Calendar/Title/Location/Category, all-day, Start/End, Repeat/Reminder, Description|Attachments|Attendees); the dialog is **90% opaque** and can be dragged by its title bar. Events and tasks are stored locally on this Mac. The selected-day title font/color (and matching nav arrows) are under Calendar → Fonts or Settings → DagoDesk display. **Import invites:** when someone emails a calendar event (`.ics` / `.ical` / `.vcs` / `text/calendar`), open the message and click **Add to Calendar** on the attachment — or use **Calendar → Import Calendar…** / drag an invite file onto the Calendar tab.

**Right rail:** Collapsible trailing column with **Weather** and **Games** tabs. Weather is a vertical 7-day Reno, NV forecast (Open-Meteo: highs/lows, precip, wind/gusts; refresh from the strip or **View → Refresh Reno Forecast**). Games lists Atari / GameWeaver links.

- **Attachments** — open/save files on the selected message (also listed under the header when present). Run **Get Mail** once to backfill Microsoft attachments on older messages.

## Microsoft 365 / Outlook setup

Microsoft blocked username/password IMAP (“basic auth”). This app signs in with **OAuth** and uses **Microsoft Graph** for Inbox + send.

### 1. Create an Azure app (once)

1. Open [Azure Portal → App registrations](https://portal.azure.com/#view/Microsoft_AAD_RegisteredApps/ApplicationsListBlade) → **New registration**
2. Name: e.g. `DagoDesk` (display name only — anything is fine)
3. Supported account types: **Accounts in any organizational directory and personal Microsoft accounts**  
   (If you leave this as single-tenant, Tenant in the app cannot be `common` — use your Directory/tenant ID instead. Error **AADSTS50194** means this mismatch.)
4. Redirect URI:
   - Platform: **Public client/native (mobile & desktop)** — not Web
   - URI: `macpopmail://auth` (exact spelling; do not change this)
5. Register → copy the **Application (client) ID**
6. **Authentication** → enable **Allow public client flows** = **Yes**
7. Under **Authentication**, confirm `macpopmail://auth` is listed under **Mobile and desktop applications**
8. **API permissions** → **Microsoft Graph** → Delegated:
   - `User.Read`
   - `Mail.Read`
   - `Mail.Send`
   - (openid / profile / email / offline_access are requested by the app at sign-in)
9. Click **Grant admin consent** if your work tenant requires it (personal Outlook.com usually does not)

No client secret is needed (public client + PKCE).

### 2. In DagoDesk

1. **Settings** → Sign-in method → **Microsoft 365**
2. Paste **Application (client) ID**
3. Tenant: `common` (default), or your Directory (tenant) ID if the Azure app is single-tenant, or `consumers` for personal-only
4. **Sign in with Microsoft…** → a login window should open → approve permissions
5. **Save**
6. **Check Mail** / **Compose**

Tokens are stored in Keychain only.

### Spinner never stops / sign-in hangs

That almost always means Azure never redirected back to the app.

1. In Azure → your app → **Authentication**
2. Add redirect (if missing): platform **Mobile and desktop applications**, URI **`macpopmail://auth`**
3. Remove any **Web** redirect like `https://…` if that is all you added
4. **Allow public client flows** = **Yes** → Save
5. Quit the Mac app, Clean Build Folder, run again, click **Sign in with Microsoft…**
6. Watch the login window: if Microsoft shows **AADSTS50011** / redirect URI mismatch, the Azure URI is still wrong
7. Use **Cancel sign-in** in Settings if the spinner is stuck, then retry after fixing Azure

## Password POP / IMAP accounts

1. Settings → Sign-in method → **Password**
2. Identity + POP3 or IMAP + SMTP as usual (security: **TLS** or **STARTTLS**)
3. Password → Keychain
4. Check Mail / Compose

## Yahoo Mail

### Automated OAuth (Sign in with Yahoo)

1. Settings → Sign-in method → **Yahoo**
2. Enter your Yahoo Developer **Client ID** (and Client Secret if the app requires it)
3. App callback / redirect URI must be exactly `macpopmail://auth`
4. Request **mail-r** / **mail-w** scopes (Yahoo approval required for IMAP/SMTP tokens)
5. **Sign in with Yahoo…** → Save → Get Mail

### App password (no Developer app)

1. Settings → Sign-in method → **Password** → **Use Yahoo Mail defaults**
2. **Create Yahoo app password…** (Account Security → External connections)
3. Paste the app password on Identity → Save → Get Mail

## Proton Mail (Bridge)

Proton does not offer public IMAP. Use [Proton Mail Bridge](https://proton.me/mail/bridge) on a paid plan:

1. Install Bridge, sign in, leave it running
2. Settings → Sign-in method → **Password** → **Use Proton Mail Bridge defaults**
3. Identity: your Proton address + the **Bridge mailbox password** from Bridge Mailbox details (not your Proton login password)
4. Confirm the IMAP/SMTP ports match Bridge. Defaults are `127.0.0.1:1143` and `1025`. A Proton address is enough: Save fills those Bridge hosts if the account still has the Outlook defaults. DagoDesk signs in to Bridge with IMAP LOGIN, then tries STARTTLS and SSL on `127.0.0.1` and `::1`, and the next few ports if Bridge moved them.
5. Save. DagoDesk checks the account and lists it under Mailboxes. If mail does not appear, the status bar at the bottom of the mail window shows the Bridge error. The status bar text is two sizes larger, with a little more padding around it. Leave Bridge open while you read or send mail.

## What works

| Feature | Status |
| --- | --- |
| Microsoft OAuth (PKCE) + Graph Inbox/send | Implemented |
| HTML mail view + images (Graph) | Implemented |
| POP3 / IMAP password receive | Implemented |
| SMTP password send | Implemented |
| STARTTLS (Proton Bridge, many SMTP 587) | Implemented |
| Yahoo OAuth (XOAUTH2 IMAP/SMTP) | Implemented |
| Yahoo app-password defaults | Implemented |
| Local folders Inbox/Sent/Drafts/Trash | Implemented |
| Drag to folder + right-click Move to Trash | Implemented |
| Spam folder + Flag messages | Implemented |
| Folder menu (all mailboxes) | Removed — use sidebar / drag-drop |
| Keychain secrets | Implemented |

## Limitations

- Microsoft path uses **Graph**, not IMAP/SMTP sockets (basic auth is blocked by Microsoft)
- Graph Inbox only (no full folder tree sync)
- Work tenants may require **admin consent** for Mail.Read / Mail.Send
- You must create your own Azure client ID (not shipped in the repo)
- HTML viewing + remote/inline images for Graph mail; file attachment download UI still limited
- Multi-account: Get Mail checks every configured account into one mailbox; pick a default for sending
- Proton Mail requires Bridge running locally (no direct `mail.proton.me` IMAP)

## Security

- Do not commit passwords, tokens, or Azure secrets
- Redirect scheme: `macpopmail://auth` (Info.plist)

## Layout

```
DagoDesk/
  README.md
  DagoDesk.xcodeproj/
  MacPopMail/   # source files (internal folder name)
    Services/   # POP3, IMAP, SMTP, Microsoft OAuth, Graph
    Views/
```
