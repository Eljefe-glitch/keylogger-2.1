# KeyLog — on-device keyboard logger for iPhone

KeyLog is a two-part iOS project:

- **KeyLogKeyboard** — a custom keyboard extension that looks and behaves like the
  stock iOS keyboard and, on every key press, appends the key (with a timestamp)
  to a log file that lives only on the iPhone.
- **KeyLog** — the companion app that shows what was typed today (as a list of
  key events or as one block of reconstructed text) and per day, with copy,
  share and delete.

No App Group, no entitlements, no network. Recent keystrokes are handed from the
keyboard to the app through a private, app-owned named pasteboard.

## Requirements

- To **build**: a Mac with Xcode 15+ … **or no Mac at all** — GitHub builds the
  IPA for you (see "Build on Windows with GitHub" below).
- To **install**: an iPhone, a USB cable, and a Windows PC running
  [Sideloadly](https://sideloadly.io) (or AltStore). A **free** Apple ID works;
  apps signed with it expire after 7 days and need re-sideloading. A paid
  developer account ($99/yr) gives 1 year.
- Optional: [XcodeGen](https://github.com/yonaskolb/XcodeGen) — installed
  automatically by the GitHub workflow; on a Mac: `brew install xcodegen`.

## Upload to GitHub → download the IPA (no Mac, no edits needed)

You only upload the project. GitHub builds it and publishes `KeyLog.ipa` on the
repo's **Releases** page.

1. **Make a GitHub account** (github.com) if you don't have one, then create a
   new repository: **+** → *New repository* → name it `keylog` (Private is fine)
   → *Create repository*. Don't add a README or .gitignore.
2. **Upload everything.** On the empty repo page click *uploading an existing
   file*, then drag in `project.yml`, the `KeyLog/` folder, `docs/`, `README.md`,
   and the `.github/` folder (in Windows Explorer turn on *View → Show → Hidden
   items* to see `.github`). Click *Commit changes*.
   - The `.github` folder contains the build workflow — without it nothing runs.
   - Git alternative: `git init`, `git add .`, `git commit -m "first upload"`,
     `git branch -M main`, `git remote add origin <repo URL>`,
     `git push -u origin main`.
3. **Wait for the build.** The repo's **Actions** tab shows *Build KeyLog IPA*
   running by itself (3–6 minutes). A green tick means success. If it's red,
   open the run → the failed step's log (or the *build-logs* artifact) shows the
   error — send it back to me.
4. **Download the IPA.** Open the repo's **Releases** page (right-hand side of
   the repo home) → newest release → download **KeyLog.ipa**. (The same file is
   also under the run's *Artifacts* as `KeyLog-ipa.zip`.)
5. **Sideload it to the iPhone from Windows** with
   [Sideloadly](https://sideloadly.io):
   - install Sideloadly, open it, connect the iPhone by USB (unlock it; tap
     *Trust* if asked),
   - drag `KeyLog.ipa` into Sideloadly, type your Apple ID, click **Start**, and
     enter your Apple ID password when asked,
   - on the iPhone if prompted: Settings → General → VPN & Device Management →
     your Apple ID → **Trust**.
6. **Enable the keyboard:** Settings → General → Keyboard → Keyboards → Add New
   Keyboard… → **KeyLog**. Then tap **KeyLog** in the list and turn on **Allow
   Full Access**. Open the KeyLog app → **Setup** tab → the health check should
   turn green once you type with the keyboard.

> Using `com.example` bundle IDs works for sideloading. To use your own prefix,
> add a repository **variable** `KEYLOG_BUNDLE_PREFIX` (e.g. `com.yourname`) in
> *Settings → Secrets and variables → Actions → Variables* — the workflow
> substitutes it automatically.
> Re-upload after any edit: the workflow rebuilds and posts a new release.
> A free Apple ID's signature expires after 7 days — redo step 5 to refresh it.

## Build and install on a Mac

1. **Set your bundle IDs** (same as step 3 above) in `project.yml`.
2. **Generate the project:** `xcodegen generate` → `open KeyLog.xcodeproj`.
   (Or make the targets by hand: an app target with `KeyLog/App` + `KeyLog/Shared`,
   and a keyboard extension target with `KeyLog/Keyboard` + `KeyLog/Shared`.)
3. **Sign both targets:** select the project, then each target → *Signing &
   Capabilities* → pick your Team. No capability to add — App Groups are not used.
4. **Run on the iPhone:** plug it in, choose it as the run destination, Run.
   (First time: on the iPhone, Settings → General → VPN & Device Management →
   trust your developer certificate.)
5. **Enable the keyboard:** Settings → General → Keyboard → Keyboards → Add New
   Keyboard… → **KeyLog**. Then tap **KeyLog** in the list and turn on **Allow
   Full Access** (needed so the keyboard may pass what you type to the app).
6. Open the KeyLog app, read the **Setup** tab — its health check turns green
   once keystrokes arrive.

## Use

- In any text field, hold the **globe** key and choose **KeyLog**.
- Type as usual.
- Open the **KeyLog** app: what you typed is imported into the **Log** tab
  automatically every time the app comes to the foreground.
- If nothing arrives: open the Log tab's ⋯ menu → **Sync from Keyboard**, or
  long-press the keyboard's **globe** key (that copies the log to the normal
  clipboard, then tap the **Paste** button on the Log tab). This fallback is
  also how it works if you leave Full Access off.
- The **Days** tab lists every saved day (search, share, delete); deleting a
  day or clearing all also clears the keyboard's copy on its next run.
- Logs older than 30 days are pruned automatically.

## Will people notice it is a different keyboard?

The keyboard is deliberately styled to pass for the stock one:

- same QWERTY / 123 / #+= layout, key sizes and spacing (space bar ≈ 4 letters wide,
  blue return key on the letter page, grey "return" on the digit/symbol pages);
- same key colours and backdrop, following the text field's appearance (light
  keyboard in a light form, dark in a dark form — not just the phone's mode);
- shift key shows lowercase letters, tap = shift one letter, double-tap = caps
  lock (the shift key inverts, like iOS), hold-delete repeats and holding ~2 s
  deletes the whole word;
- the return key label follows the field: "Search", "Send", "Go", "Done", …;
- a **smiley (emoji) key** sits in the bottom row next to the globe, like the
  stock keyboard, and opens a built-in emoji page (no dependence on the system
  Emoji keyboard being enabled);
- there is no status strip, no banner, no logo, and nothing is shown on screen.

What still gives it away (unavoidable for any third-party keyboard):

- **It is only there when you select it.** iOS only shows a custom keyboard when
  you switch to it with the globe key; the system keyboard is what appears in
  apps you have not switched in. Nothing can run invisibly in the background.
- The **globe key** is always present (iOS requires it) and the letters have no
  autocorrect/next-word suggestions.
- On a phone where KeyLog is the only third-party keyboard, holding the globe
  opens the keyboard picker on first use.
- The KeyLog app is installed on the home screen.

## What is logged

| Key pressed | Logged as |
|---|---|
| Letter, digit, punctuation, space, return | `character` with the typed text (shift applied) |
| Delete | `backspace`; removes the matching character from the reconstructed text |
| Hold delete ~2 s | `deleteWord` with the deleted word |
| Shift / double-tap shift | `shift` (on / off / caps lock) |
| 123 / #+= / ABC / globe | `modifier` |
| Keyboard appears or focus/cursor moves | `field` with up to 24 characters before the cursor |

Storage: one file per day, `Logs/YYYY-MM-DD.log`, in the **app's** private
Application Support directory. The keyboard keeps its own copy in its own
container and publishes a snapshot to a named pasteboard (`KeyLogTransfer`);
the app imports it on launch/foreground. Each log line after a one-line header is:

```
unixTime<TAB>kind<TAB>JSON-string
```

The pasteboard snapshot is one text string:
`KeyLogClipboardV1:z:<base64 of raw-DEFLATE JSON>` (or `:1:` when small and
uncompressed).

## Limitations

- **Only typing done with the KeyLog keyboard is captured.** iOS does not let a
  keyboard extension observe the system keyboard or other keyboards.
- **Password fields:** iOS gives the keyboard no text context in secure fields,
  so characters are still logged but the reconstructed text can drift if you
  delete; the event list stays accurate.
- **Full Access** is what lets the keyboard write the shared pasteboard. Without
  it, use the globe long-press + Paste button fallback.
- The log is **not encrypted** — it is local to the device, but anyone who can
  unlock the iPhone and open the app can read it.
- **Landscape** shows the same key layout (not the stock compact landscape
  layout), and there are no key-press click sounds/haptics.

## Project layout

```
project.yml                            XcodeGen spec (no entitlements)
.github/workflows/build-ipa.yml       GitHub Actions: builds an unsigned KeyLog.ipa on macOS runners
KeyLog/
  Shared/KeyLogStore.swift             log format, append/read/prune/import
  Shared/KeyLogTransfer.swift          clipboard/ named-pasteboard hand-off
  Keyboard/KeyLayout.swift             key definitions for letters / numbers / symbols
  Keyboard/KeyButton.swift             key rendering (no image assets needed)
  Keyboard/KeyboardViewController.swift  keyboard logic, text entry, publishing
  Keyboard/Info.plist                  NSExtension declaration (RequestsOpenAccess)
  App/KeyLogApp.swift                  SwiftUI app entry
  App/Models/LogDay.swift              day view model, label/format helpers
  App/Models/LogWatcher.swift          observable snapshot, keyboard imports
  App/Views/ContentView.swift          tab bar
  App/Views/LogView.swift              today's events / reconstructed text
  App/Views/DaysView.swift             all days, day detail, share sheet
  App/Views/SetupView.swift            instructions + health check
  App/Info.plist
docs/keylog-selftest.html              browser self-test of the pure logic
```
