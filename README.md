# On Track

A personal daily planner for iPhone, iPad and Mac (SwiftUI, iOS 17+, WidgetKit), built for a cardiology
fellow's routine: timed podcast listening, ACC/AHA and ESC guideline sections with paired landmark trials,
Anki, in-training exam practice questions, echo board review, a daily exercise program, Spanish practice
and fuel (fluids and protein). It has two profiles, an optional pregnancy plan, a Home tab (Govee lights,
LG and Vizio TV remotes, Spotify) and Home and Lock Screen widgets.

This is a public copy of a private working repository, with no history. Household-specific values are
not in this repository: they load at runtime from `Personal.config` (see below).

## Layout
- `App/` screens, `Shared/` model, logic and bundled data (compiled into the app and widget), `Widget/`.
- `Mac/` the Mac app. `Tests/` logic tests. `Tools/` helper scripts for the owner's Mac.

## Build
Open `OnTrack.xcodeproj` in Xcode. To build for your own device, change the development team, bundle IDs
and app group to your own. Guideline PDFs are not included: `Tools/prepare_guideline_pdfs.py` stages them
from a local library, and only their checksums and section locations are in the repository.

Logic tests: `bash Tests/run-fuel-podcasts.sh`, `bash Tests/run-home.sh`.

## Personal.config
Private values (the second profile's name, family plan seeds, a hosted timeline link, the Email tab's
account and device UDIDs for the Mac helpers) live in a JSON file that is gitignored here. The owner keeps
it in the private repository at `personal/Personal.config`; `bash Tools/link_personal.sh` copies it to
`Shared/Personal.config` (bundled into the app and widget) and to
`~/Library/Application Support/OnTrack/Personal.config` (read by `Tools/*.py`). Without it the app runs
with generic defaults: profile "Partner", no seeded pregnancy, no hosted timeline, a placeholder email
account. The format is in `Personal.example.config`.

The second profile's name is also its saved key, so a device with existing data must run a build made with
the same `partnerName`.

## Keys and accounts
No keys are included. The Govee API key, your Spotify developer app's client ID and tokens, and TV
pairings are entered in the app and kept in the Keychain on each device.

## Third-party material
`Shared/lg-webos-pairing.json` is the pairing manifest from the MIT-licensed lgtv2 project.
Guideline and trial names, figure and table titles, and page references are citations only; no guideline
text is included.
