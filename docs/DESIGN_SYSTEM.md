# Dayora design system

## Precedence

Where sections of this document differ, the later one applies. Use the transparent Home wordmark, with rising sun on the d and ordinary o. Use white over the wave header and a contrast-aware wordmark elsewhere. Preserve aspect ratio and the single Dayora semantic label. The launcher has its [own icon](#app-icon).

Keep DM Sans, Follow system and five palettes. The rendered Home heading uses 600 at 24/36 over the export preset of 700 at 24/30. Use #626B77 for muted light text and #080808 for System Dark. Indigo retains mango emphasis on its indigo surface. Compact navigation floats above safe insets with a 60 dp bar, 64 × 40 selected region and four named icon destinations. Allow large text to scroll.

Motion of the sign-in pages: `lib/features/auth/auth_motion.dart`. It has a still version for reduced motion. Preserve real availability and validation copy.

## Micro-interactions

Added 26 December 2026 with flutter_animate 4.5.2. Shared pieces live in [motion.dart](../lib/shared/motion.dart), and durations in [tokens.dart](../lib/core/tokens.dart) follow the approved timing table below.

| Interaction | Behavior |
|---|---|
| Home sections, Notes cards, alarm and reminder cards, empty states, volume warning | One 180 ms fade and 8 dp lift on first appearance, staggered by 30 ms up to five steps. Data refreshes never replay it. Search results appear without it. |
| Quick actions, pinned notes and Notes cards | Scale to 97% over 100 ms while pressed |
| Navigation, hub tabs and Notes label filters | 150 ms selection. The navigation icon springs in |
| Alarm card on and off | 180 ms color change |
| Weekdays | 120 ms selection |
| Reminder completion | 150 ms filled check, shown immediately and reverted if saving fails |
| Home progress bar | 240 ms fill |
| Bottom sheets | 240 ms in, 180 ms out |

Reduced motion shows final states directly. Auth motion is unchanged. Still open from the timing table are item removal, snackbar timing, picker transitions and a dedicated highlight for a newly created alarm.

## Appearance

Follow system is the default automatic preference. It selects System Light or System Dark according to Android. Offer exactly five manual themes. Apply changes immediately, persist offline and synchronize preferences.

| Theme | Approved pair | Direction |
|---|---|---|
| System Light | #4263EB / #F7F8FA | Blue accent on light background |
| System Dark | #91A7FF / #080808 | Light blue on near-black |
| Raspberry Pink + Mint Frost | #C2185B / #C9F2E4 | Raspberry and mint |
| Laser Lemon + Night Shift | #EFFF4F / #10131A | Dark dominant |
| Indigo Flame + Melted Mango | #4B3FCF / #FFCE6B, accent fills #FFB84F | Indigo dominant with mango actions |

Use semantic color roles across screens. Verify supporting surfaces, text, outlines, focus and status colors in all themes before approval. Exclude Atomic Orange, Ice Cream Blue and Blueberry Void.

## Shared rules

- Modern Minimal. Use the integrated Branding V2 wordmark and “Make every day count.” Bundle DM Sans locally and use Material Symbols Outlined for controls. Use the approved type scale below.
- Almost static motion with essential feedback only. Respect reduced motion and font scaling.
- Standard page margins 20dp, section spacing 24dp, standard component radii 12–16dp. Every interactive target measures at least 48 × 48dp, including small symbols and selectors.
- Use available width. Compact below 600dp uses a single pane with bottom navigation. Medium spans 600dp to below 840dp. Expanded starts at 840dp. Option B uses adaptive layouts without requiring extra exports. Respect safe areas and keyboard insets.
- Distinguish local persistence, pending upload, synchronized and failed sync.

## Color roles

[Palette](../lib/core/palette.dart) is the exact source for semantic colors. DayoraColors exposes it through ThemeData. The dashboard body colors inform the following values (hex).

| Theme | Background | Surface | Elevated | Text | Secondary text | Divider | Selected | Pressed action |
|---|---|---|---|---|---|---|---|---|
| Light | F7F8FA | FFFFFF | FFFFFF | 191C1E | 495057 | E2E5EB | EDF2FF | 364FC7 |
| Dark | 080808 | 191919 | 222222 | F3F4F6 | 9CA3AF | 2A2A2A | 1E243B | A6B8FF |
| Raspberry | FFF5F8 | FFFFFF | FFFFFF | 241B20 | 65535D | EEDCE4 | FCE4EC | A3154C |
| Lemon | 10131A | 181C26 | 212633 | F1F4F8 | A6B0C2 | 272D3D | 2B301F | DCEB45 |
| Indigo | 4B3FCF | 392FA8 | 312894 | F8F8FF | E9E6FF | 5E53D9 | 2B2285 | F5C156 |

Indigo retains its dominant backdrop and mango actions. Secondary text is lightened for readability. Light focus and action text use pressed blue for contrast. Use selected surface and focus ink for navigation selection. Functional outlines use 68717C on light canvases and ADB5C4 on dark ones. Dividers are decorative. Disabled text and controls mix 48% and 10% ink into surface.

Light error/success/warning are BA1A1A, 1E6B43 and 784600. Dark equivalents FFCECC, ACF9C8 and FFDF91 preserve readability. Containers mix 7% role color into surface. Local, pending, synced and failed labels use muted, warning, success and error respectively. Low, medium and high priorities use muted, warning and error. Pass actual outcomes only. Preview labels are examples.

Persist only stable NoteColor names in later storage work. Plain follows surface. Blue, green, yellow, lavender, pink, peach and gray start at E8EDFF, E5F2E9, FFF0D8, F2E8FC, FCE5EC, FBE5D5 and E8EAED. Raspberry blends 8% surface. Dark canvases blend 88% to keep light ink readable. All use theme ink.

## Type and assets

DM Sans size/line height in sp with Flutter height set to line divided by size. Headlines 34/40 and compact 24/30 at 700. Section 22/28 and titles 17/24, 15/20, 13/18 at 600. Body 15/22, 13/18, 12/16 at 400. Buttons 14/20 at 600. Labels 12/16 and 11/14 at 500. Preserve system scaling. The generated 28px preview is superseded.

- [DM Sans upright variable](https://github.com/google/fonts/tree/main/ofl/dmsans) bundled under assets/fonts with SIL OFL. No runtime fetch.
- [Material Symbols Outlined](https://github.com/google/material-design-icons/tree/master/variablefont) under assets/icons with Apache 2.0 license. Modified by subsetting with Flutter font-subset to E8B6 E8F4 E8F5 E5CA E5CD E145 E88E E855 E5C4 E5CC E876. Extend this subset before adding glyphs. Both licenses are registered in main.dart.
- The wordmark is one picture, `dayora_v4.png` in the Android resources. Flutter colours it for each theme, the native alarm screen uses the same file.

## Layout and behavior

Spacing scale 4, 8, 12, 16, 20 and 24dp. Controls 12dp radius, cards/dialogs 16dp and sheet top 20dp. State and modal tokens are 100 and 180ms, zero with reduced motion. The chosen appearance updates at once, is stored with the account and synchronized.

DayPage scrolls within SafeArea and resizes with the keyboard. Form and modal width limit 560dp. Standard page inset 20dp, wider windows 24dp. AdaptiveGrid wraps intrinsic heights in up to 1/2/3 columns. Navigation uses a bottom bar, a rail or a sidebar.

Use 48dp minimum targets, explicit icon labels and text status cues. Check enabled text at 4.5:1 and meaningful boundaries at 3:1. Calendar arithmetic, alarm delivery, auth, saves, sync and export are outside these primitives.

## Primary navigation

The shared navigation uses 24dp outlined symbols, medium labels, 48dp minimum targets and a divider on the surface. Selected items use the selected surface and focus ink. Other labels use muted ink. Bottom controls use four columns with a two-by-two fallback at large text sizes. Medium uses a scrollable labeled rail. Expanded uses a sidebar. DayPage owns content safe areas and keyboard scrolling. Navigation owns its separate SafeArea. Transparent system bars receive foreground brightness from the palette. State transitions respect the motion token.

The existing official Symbols subset grew from 16,944 to 25,856 bytes. Added Home E88A, description E873 and settings E8B8 with Flutter font-subset using the original local variable font. Alarm E855 was already present. Preserve these additions alongside all eleven prior code points on regeneration.

## Navigation and interaction

Production compact navigation uses exactly four icon-only destinations in order, Home, Notes, Reminders and Alarms, and Settings. Preserve accessible labels, selected states and at least 48 dp targets. The clock opens the shared tabbed hub. Set an Alarm and Create a Reminder follow their respective tabs. Keep both direct Home actions. Maintain branch state and Android Back where compatible. Preserve rail/sidebar behavior for larger windows, compact and landscape support, DM Sans, Branding V2, Modern Minimal, almost static motion, Follow system default and all five approved palettes.

| Interaction | Duration |
|---|---:|
| Navigation selection | 150 ms |
| Alarm toggle | 180 ms |
| Alarm card transition | 180 ms |
| Time picker | 180 ms |
| Time selection | 100 ms |
| Bottom sheet | 240 ms |
| Weekday selection | 120 ms |
| Volume warning | 180 ms |
| Alarm creation highlight | 200 ms |
| Reminder completion | 150 ms |
| Item removal | 180 ms |
| Snackbar transition | 150 ms |
| Priority selection | 120 ms |

Respect reduced motion, with instant or minimal non-spatial feedback. Snackbar transition duration is independent of the readable timeout. Use semantic roles for every palette, with System Dark #080808.

## Component rules

These replace the earlier timing table where they differ.

- Motion: press 100, selection 160, switch 180, navigation and content 200, dialog 240, page 260, sheet 280, dismissal 220 ms. Ease out, no overshoot. Reduced motion is immediate.
- Set the DM Sans optical size to match the font size with `.sized()` in `lib/core/tokens.dart`.
- Radius: Home cards 24, Notes 22, alarms and settings 16, form groups and buttons 12, sheets 28.
- Buttons are 48 high. Sheet footers use pills and a muted Cancel. Authentication actions are raised with radius 16.
- Use `Palette.tone()` for badges, icon tiles and notices. Do not add one-off colours.
- Show completion only after the save succeeds. Show progress only after 500 ms.
- Notes collections and editors have no primary navigation. Alarm preferences and Permissions keep it.

## Interface rules

- One-line text dialogs use `askText` in `lib/shared/prompt.dart`. Do not create a controller beside `showDayDialog`.
- Generic plus on Notes opens the Create sheet with Text note and List. Labelled quick actions open their editor directly.
- Archiving from the editor returns to Notes and shows "Note archived" with Undo for 6 seconds.
- Trash has no search. Its header action is Delete All, a pill using the error tone, hidden when Trash is empty.
- The profile banner uses `Palette.banner` and `Palette.bannerAccent`. Badge text on it must reach 4.5:1 in every theme except the approved System Light.

## Top bars

- Notes and Reminders & Alarms have no page heading. Their first row starts 12 below the safe area.
- Notes: search fills the row, followed by the layout toggle and overflow menu, each 48 with a gap of 8. Label chips follow only when labels exist; tapping the selected chip clears it.
- Reminders & Alarms: the segmented tabs fill the row. Reminder activity sits beside them on the Reminders tab.
- `AddButton` is always the rounded square with radius 16. The round version is removed.

## Notes

For the Notes section this supersedes the V4 card style, the F.2 Notes top bar and label chips, and the Trash wording.

- Top bar: one pill, at least 52 high, 12 from the edges, fixed above the list. Menu, search, layout toggle, sort. Archive has the same bar without sort. Deleted has the menu, its title and Delete All.
- Drawer: over the whole app, up to 320 wide, spring motion, closes by scrim, drag or Back. Order: Dayora, Notes, Labels (Edit, labels, Create new label), Archive, Deleted.
- Cards: radius 12, padding 14, gap 8, no shadow, date or divider. Plain notes have a hairline; coloured notes have none. Selected cards have a 2.5 accent outline.
- Checklists show open items first and count the checked ones. Notes without a title show only their text.
- A label view also lists its archived notes under an Archive heading.
- Sort by Custom, Date created or Date modified (default). In Custom, hold and drag a card to move it within Pinned or Others.
- Motion: opening a note grows from its card over 320 ms, page and layout changes fade through over 300 ms. Reduced motion shows final states directly.
- Archive and Delete from the library are not confirmed. Each offers Undo for 6 seconds.

## Note colours, alarms and headers

Replaces earlier rules where they differ.

- Notes grid: always two equal columns (`lib/shared/masonry.dart`), gutter 8, outer margin 12, full screen width. Each card goes to the shortest column. Text scaled by about a third or more uses one column.
- Note colours: `NoteColor` holds a light, dark and Indigo value. Take text, icon, accent and border colours from `Palette.noteStyle()`; text on a note must reach 4.5:1.
- Alarm cards: radius 20, padding 20/16, time 48, 10 between repeat label and time, 8 between cards. The default name "Alarm" is not shown. Seven chosen days read "Every Day".
- Routed sheets follow the finger from the sheet or the area above it. A tap on the handle or above the sheet closes it without saving, like Back.
- Reminder cards lead with a bell. Completion is a check button on the right.
- Lemon and Indigo use their accent for the profile banner, selected tab and selected destination, with dark ink (`banner`, `bannerInk`, `activeTab`, `activeNav`).

## Menus, lists and pictures

- Small menus (`showFloatingMenu`): grow from their control in height, opacity and slight scale, 48 px rows, no scrim. Used for New note (Text, List), Sort by and Add to note.
- Alarm and reminder cards share radius 20, padding 20/16/16/16, an 88 px minimum content height and 8 px between cards. Repeat days stand 14 px below the time. The reminder bell takes the title's colour and 1.25 times its size.
- Banner circles come from `Palette.bannerCircles`. Lemon and Indigo use deeper shades of their own colour, because white was not visible on them.
- Every Settings link icon is an outline icon in `Palette.action`.
- New list items are real checklist rows with the cursor in them. Enter opens the next one. An empty one disappears when it loses focus.
- Pictures: first one at the top of the card with a count for more; all of them above the title in the editor.
- Conflicts: both versions side by side in text, then Keep my version, Save my text as a new note, Use server state.

## Home, completion and new lists

Replaces earlier rules where they differ.

- List items: drag handle, checkbox and cross all lie inside the row; the checkbox and cross are 48 px targets. A removed item leaves the screen at once. Using a row control does not close the keyboard.
- A new list opens with one empty item and the cursor in it. That first item stays when it loses focus; later empty ones disappear.
- Reminders of the day: a tap completes the reminder, strikes it through and keeps it in place. A second tap takes that back. A long press opens it. The change is shown at once and reverted with a notice if saving fails. Home, Reminder activity and Reminders share this (`lib/features/reminders/today.dart`).
- Today's progress counts every reminder due today and every reminder completed today. Pending and Completed open Reminder activity on that tab. An entry changed there stays until the tab changes.
- A new day starts at 00:00 local time. Greetings: morning from 00:00, afternoon from 12:00, evening from 18:00, night from 22:00.
- Every card that can be tapped eases to .97 while held (`SurfaceCard`), as do the progress tiles and Appearance choices, but not for a scroll or for a button inside. Tabs, repeat presets and note labels are at least 48 px tall to the finger; their look is unchanged. Settings cards arrive like those of the other main pages.
- At large text a one-word tab label shrinks instead of breaking.

## Reminder logic and scrolling

Replaces earlier rules where they differ.

| Action | Alert | Today's progress | Later days |
| --- | --- | --- | --- |
| Notifications off (muted) | None. Crossed-out bell, "Muted" | Still counts | Unchanged |
| Enabled off (paused) | Cancelled, also one already shown | Does not count; what was completed today stays | Nothing until it is on again |
| Enabled on again | From the next time | A time that passed while it was off is not due | Unchanged |
| Open or swipe a notification | It goes away | Stays pending | Unchanged |
| Complete | It goes away | Struck through, counted as completed | Unchanged |
| Undo | Comes back only if the time is still ahead | Pending again | Unchanged |

- A card, the editor and Home act on one occurrence (`currentEntry`): today's, else the next, and for a single reminder its only one. Completing it never moves on to the following one.
- Order on Reminders: Overdue, Today, Tomorrow, Upcoming, Off, Completed. Pending holds today only and marks what is overdue. Missed holds earlier days, one entry per reminder.
- (Replaced below: completion is limited to today.) The editor's completion button acts at once and leaves the editor open. Name, time, repeat and both switches apply with Save changes. An overdue reminder can be renamed, muted or paused without a new time.
- Turning on a single alarm whose time has passed sets it for the next time the clock shows it.
- Pages use `PageScroll` (`lib/shared/page_scroll.dart`): always scrollable, clamping with Android's stretch, full height. Sheets and menus do not, so that a drag still moves the sheet.

## Completion only today

Replaces earlier rules where they differ.

- Reminder cards use a hollow circle (`CompletionRing` with `clear`), filled with a check once completed, with the title struck through. It replaces the check icon.
- The circle and the editor's Mark as completed appear only for a reminder of today, and for an overdue one completed today so that it can be taken back (`DayEntry.actsOn`). Tomorrow and later days show neither; they appear at 00:00, also on an open page. An overdue reminder is completed under Missed in Reminder activity.
- Editor: nothing but Mark as completed (today only) stands between Enabled and Delete / Save changes. The missing-access link and error messages can still appear. Next, Due, History and the note about future occurrences are gone. While a new date or time is not saved, Mark as completed is hidden.
- Moving a single reminder to a new time, or any reminder to a later date, withdraws all its completions. A new time for a repeating reminder keeps them.
- A single reminder completed before today leaves the Reminders page. It is not deleted: Reminder activity, Completed, Earlier keeps it, and a tap there opens it. A repeating reminder starts again with its next occurrence.

## Text styles, swiping and the reminder note

Replaces earlier rules where they differ.

**Text.** Settings is the reference and did not change. Its styles have names in `PageStyles` (`lib/core/tokens.dart`); main pages use these names and no sizes of their own.

| Name | Size / line, weight | Use |
| --- | --- | --- |
| `pageTitle` | 24 / 30, 700 | Page title, greeting, "1 of 2 done", title of an open note |
| `subpageTitle` | 22 / 30, 600 | Title of a page below, Deleted, label filter |
| `section` | 13 / 18, 600, body colour | Heading above a group (`Caption`) |
| `rowTitle` | 15 / 20, 600 | Row, card, drawer item, quick action |
| `rowDetail` | 12 / 16, 400 | Second line of a row or card |
| `copy` | 13 / 18, 400 | Running text and values |
| `link` | 13 / 18, 500 | View all and similar |

The clock on alarm cards, badges, buttons and the text typed into a note keep their own sizes.

**Swiping.** Home, Notes, Alarms, Reminders, Settings, in this order.

- The page follows the finger and settles with the spring of Flutter's page view, one page per swipe. The bottom bar changes at the half-way point; the route changes on arrival. With reduced motion the page arrives at once.
- Alarms and Reminders slide below their tabs, which stay in place, also when a tab is tapped. The bottom bar keeps its short fade and returns to the tab that was open last.
- Off while an editor, sheet or full-screen page is open. Switches and the pinned notes row keep their own sideways gesture.
- Note cards: a swipe changes the page. Hold a note to select it, then swipe that note to archive it. Undo and the Archive button did not change.
- Hidden pages are prepared one by one about 0.6 s after the app opens, so the first swipe has content.

**Reminder and alarm note.** At most 200 characters as seen (an emoji is one), three lines in the field and on the reminder card. The count shows from 151 characters. Above the limit the field says "Note cannot exceed 200 characters" and nothing is saved. "Enter a name." appears only for an empty name; a name above 160 characters has its own message.

## Pull to refresh and the bottom bar

Replaces earlier rules where they differ.

**Pull to refresh.** Home, Notes, Alarms, Reminders and Settings. There is no refresh button. Pages below these keep Android's stretch at the top; every page keeps it at the bottom.

- At the top of the page a pull opens a gap with rising resistance. The ring (`PullToRefresh` in `lib/shared/page_scroll.dart`, 24 px, the theme's action colour) grows, closes and turns with the finger. It stands below the search bar on Notes and below the tabs on Alarms and Reminders, which stay in place.
- From 72 px the refresh is armed: one light vibration per touch. Letting go earlier only closes the gap.
- During the refresh the page rests at 56 px and the ring turns, for 0.7 s at least and 12 s at most. Then the page returns with a spring that does not overshoot. With reduced motion it returns at once.
- A sideways swipe changes the page and never starts a refresh. A page that is scrolled down has to reach its top first.
- It sends waiting changes, fetches from the server and reads the page's data again. Offline it reads the local data and says "You are offline. Changes sync when you reconnect."

**Bottom bar.** It shows on the five main pages and on no page below them. Page, address and bar always agree, whichever way back is used.

- The back gesture acts only on what is in front: a dialog, sheet or menu first, then the visible page. Pages left open in other destinations stay open.
- The strips at both screen edges that Android reserves for its back gesture never start a page swipe. Back from Notes, Alarms, Reminders or Settings leads to Home, and only Back on Home leaves the app.
- A page that opens during a swipe ends the swipe and fills the screen.
- Conflict management opened from Settings or Synchronization returns to Synchronization.
- A notification closes an open dialog before its reminder opens.
- Synchronization shows "Synchronizing…" when the user asked for it, when changes are waiting and before the first synchronization, not during the regular check every few seconds.

## Indigo accent

Only Indigo Flame + Melted Mango changed. The banner and its circles, the other four themes, surfaces and the logo are as before.

- `action` is `#FFB84F`, the middle of the banner gradient: progress bars, main buttons, floating buttons, active tab and navigation pill, switches, icons. `actionPressed` is `#F2A53A`. Text on it is `#191C1E` (calculated contrast 10.0).
- `focus` and `link` stay `#FFCE6B` for accent text. `#FFB84F` reaches only 4.2 on the page colour `#4B3FCF`, too little for small text; `#FFCE6B` has 4.9.
- `brand` keeps the logo at `#FFCE6B`.
- Pending, Completed and Missed use the active tab colour. "Mark as completed" in the reminder form keeps its green success style.

## Legal notice and developer credit

- `LegalNotice` (12 sp, centred, `muted`) stands below the last action of the public sign-in pages, without card or border. `SettingsFooter` puts the credit (13 sp) above it and scrolls with the page.
- Link blue belongs to these texts only, not to the theme tokens: `#4263EB` on Light and Pink, `#91A7FF` on Dark and Lemon, `#A8D4FF` on Indigo. Calculated contrast is at least 4.6 on page and card colours. Legal links are underlined.
- The heart is an icon on the text baseline: `#E03131`, `#FF5C5C` on Dark and Lemon, `#FF8A8A` on Indigo.

## Checklists, sign-in pages and account actions

Replaces earlier rules where they differ. Colours, fonts, logo and the five themes stay as they were.

**Motion.** All durations are in `Motion` in `lib/core/tokens.dart`.

| Use | ms |
| --- | --- |
| Answer to a finger | 80, visible in the next frame |
| New or removed checklist row | 140 |
| Change in place | 100 to 200 |
| Page, sign-in page | 240 (before: 260, and 310 to 400) |
| Archive, Deleted, labels, Welcome | 250 (before: 300 and 400) |
| Dialog 240, sheet 280, note opening from its card | 280 (before: 320) |
| Logo at the start | 300 (before: 450) |

- One change is one movement. A page fades in over the page before, which stays opaque. Do not add a second entrance on top.
- Reduced motion shows the end at once, also for spinners.

**Buttons.** `ActionButton` answers at once (`PressSense`). Progress takes the place of the label and keeps size and colours. Other controls do not turn grey while something is under way; the page only stops listening.

**Account red.** Switch account, Sign out, Delete account and ending a session use `ActionKind.account`, and their dialogs `ActionKind.accountConfirm`. The colours are `accountRed`, `accountTint`, `accountFill` and `onAccountFill` in `Palette`. Text reaches 4.5:1 in all five themes, also while pressed. `error` and `primary` are different roles and did not change.

**Dialogs.** Use `DayDialog` with `showDayDialog`, or `confirmAction`. Irreversible: `destructive`. Account: `accountConfirm`. Everything else, such as moving alarms to another device: `primary`. A dialog, sheet or menu ignores taps beside it until it has arrived.

**Checklists.** The title is one line. Enter opens the next item. Items without text stay until they are deleted; cards, Home and shared text leave them out. Drag an item by its six dots; a screen reader and Alt + arrow keys can move it too. This replaces "An empty one disappears when it loses focus".

**Sign-in pages.** Fields and main buttons are 54 high. The label moves up inside the field and stays readable. An error of a field takes the place of its advice. The answer to a button appears below that button, so no field moves. The way to another page and the legal notice stand at the bottom. The keyboard covers the page and does not squeeze it.

**Export** uses the upward arrow (`Icons.upload_outlined`).

## App icon

The artwork is `assets/branding/dayora_icon.webp`: a blue square, a rising sun and a note with a check mark. It is the only source; nothing is drawn by hand.

```powershell
python tool/app_icon.py
```

The command writes all Android files, `--check` compares them with the artwork.

| Place | What is shown |
| --- | --- |
| Home, app drawer, recent apps, app info | Adaptive icon `mipmap-anydpi/ic_launcher`: blue as background, sun and note with their shadow as foreground |
| Start screen from Android 12 | The same icon, placed by the system. The background keeps the colour of the chosen theme |
| Start screen on Android 8 to 11 | The same icon, `drawable/launch_background.xml` |
| Programs that know no adaptive icons | `ic_launcher.webp` and `ic_launcher_round.webp`, 48 to 192 pixels |

- The icon is the same for all five themes and Follow system. There are no aliases and no switching.
- The light page and the rounded edge of the artwork are not part of the adaptive icon. The launcher cuts the shape, otherwise a square inside a square would appear.
- The drawing stays within 32 dp of the centre. Android never cuts the inner 33 dp.
- There is no monochrome layer, so a launcher with themed icons is not given a second design. What it does with the icon is up to the launcher.
- Status bar and notifications use a plain white Android symbol, never this icon. In the app and on the alarm screen the [wordmark](#type-and-assets) stays.
