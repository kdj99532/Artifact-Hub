# Artifact Hub

A Mac app with two tabs. **Today** is a Sorted-3-style daily planner: your tasks and your Mac's Calendar
(iCal) events for the day, together on one timeline. **Pages** keeps your claude.ai artifact pages one
click away: a sidebar of saved pages on the left, the chosen page on the right. The app opens on Today.
Separate from Float; nothing in Float is touched.

## Install on another Mac (Brittney)

1. Download **https://raw.githubusercontent.com/kdj99532/Artifact-Hub/main/updates/Artifact-Hub.zip**
   (Safari unzips it; otherwise double-click the zip).
2. Drag **Artifact Hub.app** into **Applications**.
3. First open only: the app is signed by us, not by Apple, so macOS blocks it once. Either open Terminal,
   paste this line and press Return, then open the app normally:
   ```
   xattr -cr "/Applications/Artifact Hub.app"
   ```
   or open the app, dismiss the warning, go to System Settings → Privacy & Security, and click **Open Anyway**.
4. Open it, click any page, sign in to claude.ai once. Done. Updates arrive on their own from then on.

The app is universal (Apple Silicon and Intel) and needs macOS 12 or newer.

## Automatic updates

Every copy checks `updates/latest.json` in this repo on launch and every six hours. When the build number
there is higher than its own, it downloads `updates/Artifact-Hub.zip`, swaps the new bundle into place and
offers **Relaunch Now / Later** (Later: the new version runs at the next launch). Artifact Hub → **Check for
Updates…** does it on demand. Both files are written by `release.sh`; nothing else needs to change.

To publish a new version from this Mac:

```bash
./release.sh "What changed"          # bumps the build number
./release.sh "What changed" 1.1      # also sets the version shown in About
```

It builds, zips, writes `latest.json`, installs the build here, commits and pushes. The push must succeed
for anyone else to get it. If a download could not be installed (for example the app sits in a folder the
user cannot write), the app says so and gives the zip link.

## Build locally

```bash
./build.sh
```

Builds `/Applications/Artifact Hub.app` from `ArtifactHub.swift` (universal, built in a scratch folder, then
copied in), draws the icon with `make_icon.swift`, and ad-hoc signs the bundle. Relaunch the app after
rebuilding. Requires Xcode command-line tools (`swiftc`, `actool`, `lipo`). Tested with Swift 6.3 on macOS 26.
Version and build number come from the `VERSION` and `BUILD` files.

## What it does

### Today — the planner

- **One timeline per day.** A horizontal day strip and a Monday-first mini-month on the left; the selected
  day's hero card, Calendar events and tasks on the right. Everything due on a day is in one place.
- **Tasks.** Add with the toolbar/header **+**: title, list, an optional time, a colour and notes, and an
  optional link. Tap a task to open its detail (Mark done / Edit / Delete); tap the circle to check it off.
  Tasks are saved natively in `~/Library/Application Support/Artifact Hub/tasks.json`.
- **iCal events.** Click **Connect Calendar** (once) to let the app read your Mac's Calendar through EventKit.
  Every event on the day then shows above your tasks, coloured by its calendar, with "Open in Calendar".
  **Calendars…** chooses which calendars appear. The app only reads the calendar; it never changes it.
- **Task links open in the Hub.** A task whose link is a claude.ai artifact opens that page in the Pages tab.

### Pages — the artifact viewer

- **Sidebar list** of saved pages, each a name plus a link. Click one to show it. Each page keeps its own web
  view once opened, so switching back is instant.
- **Every artifact, automatically.** A fresh install starts with all artifacts in the account (as of
  Dec 23, 2026) plus an **All artifacts** page, the claude.ai library. After that, a hidden signed-in web view
  reads that library 15 s after launch, every 30 minutes, whenever you open the All artifacts page, and from
  Pages → **Sync Artifacts Now**; every artifact link it finds that is not in the list is added. If the
  library shows nothing (not signed in yet), nothing happens until the next pass.
- **Remove sticks.** Right-click → Remove (or the delete key) takes a page off the list and remembers the link
  in `removed.json`, so the sync never puts it back. Adding the same link by hand clears that.
- **Add** with the `+` toolbar button or ⌘N: paste a link, give it a name. If the clipboard already holds a
  claude.ai link it is pre-filled. ⌘D saves whatever page the current pane has navigated to (for example an
  artifact opened from the library). **Rename** by double-clicking the name (or right-click → Rename).
  **Edit Link…** is in the right-click menu. Drag rows to reorder.
- **Merged artifacts.** When an artifact is folded into another one (the Daily todo list became the "Left for
  today" section of the Morning brief on Dec 23, 2026), its entry is pointed at the new page on the next launch,
  or dropped if the new page is already listed, and the sync never brings the old one back.
- **Chat links open in the Claude app.** A link to `claude.ai/messages` (the main chat; the Morning brief's
  "Open main chat" buttons) opens in the Claude desktop app through its `claude://` scheme instead of in the
  pane. Without the Claude app installed the link opens in the pane as before.
- **Sign in once.** All web views share the app's persistent WebKit data store, so one claude.ai sign-in covers
  every page and survives relaunches. Sign-in popups (Google) open in their own window and close themselves.
  The app never fills in credentials; you type them.
- **Refresh** with the toolbar button or ⌘R. The house button returns a page to its saved link after you have
  navigated away inside it.
- **Global shortcut** ⌃⌥⌘A shows the window from any app, or hides Artifact Hub if it is already in front.
  It works while the app is running: closing the window (⌘W) hides it and keeps the app alive; ⌘Q quits.
  Turn on **Artifact Hub → Open at Login** to have it running from the moment you sign in to the Mac.

Sharing note: the app only opens links. An artifact that is private to one claude.ai account shows a sign-in or
"not found" page on another account; share the artifact in claude.ai first.

## Keys

| Key | Action |
|---|---|
| ⌃⌥⌘A | Show / hide Artifact Hub (from anywhere) |
| ⌘N | Add page |
| ⌘D | Add the page the current pane is showing |
| ⌘R | Reload |
| ⌘1 … ⌘9 | Jump to page 1 … 9 |
| ⌘[ / ⌘] | Back / forward inside the page |
| ⌘= / ⌘- / ⌘0 | Zoom in / out / reset (shared by all pages) |
| ⌃⌘S | Toggle sidebar |
| ⇧⌘C | Copy the page's link |
| ⇧⌘O | Open the page in your default browser |
| ⌫ (in the list) | Remove the selected page |

## Where things live

- Saved list: `~/Library/Application Support/Artifact Hub/pages.json` (readable JSON; edit it with the app quit).
  Removed links: `removed.json` next to it.
- Log: `~/Library/Logs/Artifact Hub.log` (Artifact Hub → Show Log File). Page opens, loads, failures, popups,
  sync and update results.
- Sign-in cookies: WebKit's default store for bundle id `com.kaelin.artifacthub`
  (`~/Library/HTTPStorages/com.kaelin.artifacthub`, `~/Library/WebKit/com.kaelin.artifacthub`).
  Deleting those signs you out.
- Window frame, sidebar width, zoom, last page, seed version: the app's UserDefaults.
- Start flags for debugging: `--no-updates`, `--no-sync`.

## Icon

"To Do" on a diagonal, Gator orange (`#FA4616`) on Gator blue (`#0021A5`), the reverse of Float's icon.
Built as an Icon Composer `.icon` with the same blue for the dark appearance so macOS 26's Dark icon style does
not grey it out; `build.sh` falls back to a classic `.icns` if `actool` is unavailable.

## Design notes

- Single-file AppKit app, no Xcode project, built with `swiftc` like Float.
- The web views present a Safari user agent, as Float does, because Google's sign-in refuses embedded browsers
  it does not recognize.
- `target=_blank` links open in the same pane; only scripted popups get a window, so sign-in flows that need
  `window.opener` still work. Clicked links to `claude.ai/messages` are rewritten to
  `claude://claude.ai/messages?…` and handed to the Claude desktop app, which routes a claude.ai path it does not
  treat specially to the same page in its main window.
- Merged artifacts are listed in `PageStore.retiredPages`; the migration runs on every launch and is idempotent.
- The global shortcut is a Carbon `RegisterEventHotKey`, so it needs no Accessibility permission and no
  Hammerspoon entry.
- The updater replaces the bundle by moving the old one aside and the new one in; the running process keeps
  working from the unlinked files. Downloads the app makes itself carry no quarantine flag, so Gatekeeper only
  ever asks on the very first manual install.
- The sync reads `a[href*="/artifact/"]` links from the library page's DOM. If claude.ai changes that page the
  sync finds nothing and logs it; the saved list is never touched by a failed sync.
