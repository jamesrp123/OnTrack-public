# On Track for Mac

The macOS companion and its small, medium, and large WidgetKit layouts live in `Mac/OnTrackMac.xcodeproj`. Build scheme `OnTrackMac` with the owner’s existing development team. Install the signed app in Applications and open it once. Add **On Track** from the Mac desktop or Notification Center widget gallery.

## Local sync

`python3 Tools/install_checkoff_relay.py` installs the owner’s macOS relay. It reads the James profile check-off export on each of the two paired devices and delivers the most recent peer export as an inbox. The iPhone and iPad app import while open or on return to the foreground. An offline device receives the saved peer update after it reconnects to the Mac. The iOS app keeps exact reading IDs with the completion, retains completed readings for the current day's study and Anki, and selects the next unread set on the next study day.

The relay runs every 45 seconds while the Mac is awake. Xcode pairing must be valid and the devices must be reachable by Wi-Fi or USB. After installing the updated app on both devices, open On Track on each device using the James profile once. No iCloud entitlement or account changes are needed.

The Mac companion reads the current-day checklist from its private app group. It displays completion and the listed tasks. The widget refreshes on macOS’s timeline. Opening the companion keeps it refreshed when the relay writes new data.

The relay exchanges check-offs, exact study identifiers, and the state needed to advance the assignments. Nutrition entries, workout measurements, and family information stay in their own local stores. Partner’s profile and separate edition stay outside the relay.

Run `python3 Tools/checkoff_relay.py --once` for transport status. An export read and inbox delivery are transport signals. To verify application, compare the reading completion and **Next reading set** on both devices. Run `bash Tests/run-fuel-podcasts.sh` for reconciliation and history tests.

## Email tasks

James's Email tab shows reviewed Work administrative summaries and task cards, with source links, To do / Waiting / Done, and Important / Not important feedback. The Mac and iOS apps use separate private email files; they never mix email into the study check-off records. The existing paired-device relay carries these files only for the James profile. The bridge contract is `Email/BRIDGE.md` at the repository root. `ontrack-email preferences` supplies thread-specific feedback for later email reviews. A copyable proposed reply does not authorize sending.
