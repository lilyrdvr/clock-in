# Clock In

A small shared time clock: a Mac app that lives in the notch or the menu bar, and a web page for phones. Both use the same login and hours. Accounts are invite-only.

- `mac/` – the Mac app (SwiftUI). Open `mac/ClockIn.xcodeproj` in Xcode.
  - Scheme **Clock In** builds the finished app and copies it to `mac/build/Clock In.app`. Drag that into Applications.
  - Scheme **Run Checks** tests the rules and saves pictures of every screen, with made-up data, in `mac/build/check`.
- `index.html` – the web page.
- `supabase/` – database changes and their tests.

## How it behaves

- A shift started in the Mac app ends when the Mac sleeps, shuts down, or the app quits. If the battery dies, it ends at the last minute the Mac was on. "Keep going" picks it up again.
- A shift started on the web page keeps running when the Mac goes off.
- You can change, add and delete your own hours only. Entries can't overlap, end in the future, or last more than 24 hours. The database enforces this, not just the app.
- `clock_in` and `clock_out` in the database are still used by the web page and by version 1 of the Mac app.
