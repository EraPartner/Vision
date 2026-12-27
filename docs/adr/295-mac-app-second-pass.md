---
title: "ADR-295: The Mac app follows the day, the trackpad and the Mac's own state"
type: adr
status: accepted
date: 2026-12-24
tags: [adr, macos, appkit, swift, app-intents, backup, gestures, offline]
description: Shortcuts add a transaction, a receipt fills in the form, pages turn with a swipe, an open app follows midnight and backs up daily, local pages no longer wait for the internet, and a first start takes the Mac's region.
related_code: ["apps/native/VisionNative/VisionIntents.swift", "apps/native/Sources/VisionNativeCore/Screens/Transactions/ReceiptReading.swift", "apps/native/Sources/VisionNativeUI/Components/ReceiptTextReader.swift", "apps/native/VisionNative/PageSwipeView.swift", "apps/native/VisionNative/DayWatch.swift", "apps/native/VisionNative/DailyBackupScheduler.swift", "apps/native/Sources/VisionNativeCore/Runtime/KeepingAwake.swift", "apps/native/Sources/VisionNativeCore/Backup/BackupService.swift"]
---

# ADR-295 · The Mac app follows the day, the trackpad and the Mac's own state

## Status

Accepted. Swift app only. Continues [[docs/adr/294-mac-app-behaviour|ADR-294]].

## Context

A second audit looked for habits of a page in a browser: it is opened for a while, it needs the
network, and it is reloaded often. A Mac app stays open for weeks behind a closed window, and its
data is on the same Mac.

## Decision

**Shortcuts can add a transaction.** `AddTransactionIntent` takes the kind, amount, payee, account,
date and note, and asks before it saves unless the person turns that off. A payment that looks like
one already in the list is always asked about. `UpcomingPaymentsIntent` and `SpendingIntent` answer
what is due and how the month is going. All three refuse while Vision is locked.

**A receipt fills in Add transaction.** A picture or PDF can be chosen, dropped, pasted, scanned with
an iPhone, opened from Finder, sent through Services or handed over by a shortcut. `ReceiptTextReader`
reads it with Apple's Vision framework, or takes a PDF's own text; nothing leaves the Mac.
`ReceiptReading` then looks for the amount to pay, its currency, the date and the shop in English,
Dutch, French, German and Finnish. It works with fixed rules rather than a language model, so the same
receipt always gives the same answer and tests cover it. It only fills in empty fields, says which ones,
and never adds anything by itself. A payee is only chosen when its whole name is on the receipt or when it
is the only one that starts with the shop's name; another shop is offered as a new payee. The file goes on
the transaction after it is added, and Undo takes both back.

**Only the network waits for the network.** Settings, the AI chat, dossiers, the forecast and the
payment list no longer check for a connection: their answers come from the database on this Mac.
Prices, news, quotes and exchange rates still do.

**An open app follows the day.** `DayWatch` hears midnight, the first wake after it, and a changed
clock or time zone. Pages that count from today, the Dock badge, the menu bar icon and the reminders
are read again. A form that is open keeps what was typed.

**A daily backup.** The backup at quit never comes for an app that is not quit. With `backupDaily` on,
macOS picks a quiet moment (`NSBackgroundActivityScheduler`) and the app backs up when the newest
backup in the folder is about a day old. It waits while a page has unsaved work. A setting saved before
this one existed follows `backupOnQuit`.

**The Mac stays awake** until a backup, a restore or an import is done (`keepingAwake`).

**Pages turn as in Finder and Safari.** `PageSwipeView`, the window's content view, takes a two-finger
swipe when "Swipe between pages" is on and nothing under the pointer can scroll that way, a
three-finger swipe, and the side buttons of a mouse.

**A first start takes the Mac's region.** The currency, number format, date format, first day of the
week and language came from fixed values (euro, `DD/MM/YYYY`, English), so a Dutch Mac turned English
after its first launch. `NativeSettingsDefaults.app(for:preferredLanguages:)` reads them from Language &
Region and saves them once, and Reset Preferences returns to them. A database that finished the welcome
steps without saving settings keeps the values it always showed.

**The Mac's display settings reach the charts and the theme.** With Differentiate without colour,
`ChartPattern` gives each line its own dashes and each bar or stacked area its own hatching, and the
legend shows them. With Increase contrast, `VisionTheme` takes the label strengths of the High contrast
theme and stronger edges, and keeps the colours of the chosen theme.

**Analysis results are a Mac table.** They were a drawn grid with Previous and Next. SwiftUI's `Table`
scrolls through every loaded row, resizes, moves and hides columns, selects rows and copies them for a
spreadsheet. Return, a double click or the menu shows the records behind a row.

**A file dropped on a transaction is attached to it**, with an Undo step.

**Smaller parts.** The close button shows the unsaved-work dot while a page would ask before it is
left. The Edit menu has Substitutions, Transformations and Speech.

**SQL and JSON are typed into a code editor.** A SwiftUI `TextEditor` lets macOS replace straight
quotes, dashes and three dots with typographic ones, which SQLite and the JSON decoder refuse.
`CodeTextEditor` is an `NSTextView` with those replacements, spelling correction and Writing Tools
off. Esc or F5 offers the tables and columns of the chosen datasets, then SQL keywords
(`AnalysisSQLWords`).

**The window tiles to half of a small screen.** Its minimum width of 800 points is wider than half of
a 13 or 14 inch MacBook's screen (735 and 756), so macOS could not put another window beside it. The
minimum is 640 now. Below 800 the sidebar folds to its icons, which leaves the page as wide as it was at
the old minimum, and it returns once there is room. Dialogs with a fixed width shrink with the window.

**Rows of the seven smaller lists are chosen like rows of a Mac list** (payees, planned payments,
holdings and their history, net worth, money owed, the payees of Insights). `LocalDataTable.selectableRows`
gives them a click with ⌘ and ⇧, the arrow keys, Home, End, Page Up and Page Down, Select All and Copy as a
table (`RowSelection`, `SelectableRows`). Return and a double click open a row, and Delete asks to delete it
where the row's menu can. Letters do not jump to a row: a single `N` or `G` is already a shortcut.

**The category tree is an outline.** Its rows are chosen the same way, the left and right arrows close and
open a branch, and a category dragged onto another one moves under it, with Undo (`CategoriesModel.move`).

**Vision tells you when it is done.** A notice that appears while another app is in front keeps its time
until the user is back (`NativeNoticeCenter.Hold.away`); it used to vanish after a few seconds, with its
Undo. When an AI answer, an investigation or a statement import ends then, the Dock icon bounces once and,
if notifications are allowed, one says so and opens the result (`FinishedWork`). It names the work and no
data, never asks for permission by itself, and goes when Vision comes to the front.

**The calendar of a date field takes the keyboard.** Its 42 days were 42 separate buttons. They are one
stop now: arrows, Page Up and Page Down (with ⌥ by year), Home, End and Return (`CalendarStep`), and the
down arrow goes there from the typed date.

**Switches and checkboxes are the Mac's own**, in the theme's colour. They were drawings of the web
controls, so they missed what macOS does with them, such as dragging a switch and the look of an
inactive window.

**System controls are green, not blue**, unless the user picked an accent colour for macOS
(`AccentColor` in the asset catalogue).

**A planned payment goes to Calendar** from its menu or by dragging its name (`PaymentCalendarFile`): an
all-day iCalendar event that repeats and ends as the payment does. It names the payment and leaves out
the amount, because calendars are often synced or shared. Vision asks for no access to the calendar:
macOS opens the file and the user picks the calendar. A later change in Vision does not reach the event.

**Copies made for other apps end with the session.** Quick Look, the share menu, a drag and the calendar
read files that Vision writes to the temporary folder, receipts among them. They live in one folder now
(`HandedOutFiles`, readable by this user only), which the next launch clears. Copies of attachments go
when Vision quits, and the copy of a deleted attachment goes with it.

**PDF reports are drawn by the app.** They were web pages printed by WebKit: always in English, without
page numbers, and with pages that began at the paper's edge where a chapter ran over. A report is a list of blocks now
(`NativeReportDocument`), laid out on A4 pages by `NativeReportLayout` and drawn with Core Graphics by
`NativeReportPDF`. It is written in the app's language, numbers its pages, repeats the head of a long
table, lists its chapters in the outline and is tagged for VoiceOver. The recorded reports still pin
every word and figure, with one correction: the category section lists what was spent, and no longer
your income as the largest expense. This replaces the HTML document of [[docs/adr/234-electron-report-pdf-printing]] in
the app, which no longer uses WebKit.

## Consequences

The daily backup counts towards the seven that are kept, so the seven can reach less far back for
someone who also quits often.

See [[docs/architecture/native-app]] and [[docs/features/settings]].
