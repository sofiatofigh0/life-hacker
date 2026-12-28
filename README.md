# Aurelia Wellness

Aurelia is a private, offline-first iPhone fitness and wellness tracker built with SwiftUI, SwiftData,
HealthKit, Swift Charts, PhotosUI, AVFoundation, and local notifications. Its restrained cream, charcoal,
and sage interface is designed as a calm daily command center — not a gamified gym dashboard.

## Status — read this first

| Layer | State | Verified how |
|---|---|---|
| `WellnessCore` business logic, unit handling, export format, routine CSV parser | Working | `swift test` — 44/44 pass |
| SwiftUI app sources | Parse clean, Swift 5 mode | `swiftc -parse` on every file |
| Xcode project, scheme, asset catalog | Present and internally consistent | reference-integrity check |
| Simulator build | Succeeded once (before the audit rewrite) | Xcode 26 on a Mac |
| Audit rewrite type-checked on the iOS SDK | **Not yet** | next ⌘R on the Mac |
| Routine feature and schema V2 migration | Parse clean; parser tested against a real 2,204-task plan | first launch on the Mac — take an export first |

The app has been through a full-screen audit (see [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md) for the register).
The audit rewrote most of the view layer; it parses cleanly but the next ⌘R is its first real type check.
Expect a round of diagnostics, as with every change so far.

## What is implemented

- Three-step onboarding with editable evidence-informed calorie/protein suggestions, units, activity, and goals.
- Today checklist and centralized completion score for workouts, calorie consistency (90–110%), protein,
  steps, water, and supplements. Active calories never increase the food target.
- Recurring workout templates with weekday assignment, exercise search/reordering, defaults, immutable
  session copies, editable sets, extra sets/exercises, cardio details, and completion history.
- Meal-grouped food history, cached recent/frequent foods, gram-based macro math, manual foods, USDA proxy
  search, Open Food Facts barcode lookup, and camera scanner.
- Historical calendar/day editing, manual weight and 90-day trend chart with goal line, private
  three-angle photos with thumbnails, and two-date comparison.
- **Apple Health sync**: steps, active and resting energy, and average heart rate are imported for the
  last 14 days on launch, on return to the foreground, and on demand. Weights logged in the app are written
  to Health; weights recorded elsewhere (a scale) are imported for days with no manual entry.
- Full unit awareness: every field and display follows the profile's imperial/metric choice.
- **Demo mode** runs against a separate in-memory store with a generated five-week history. Your own
  records are never modified by it. Settings can also scan for — and remove — fixtures that an earlier
  build's demo mode wrote into the real database.
- **Routine**: import a dated daily checklist from CSV (skincare, oral care, meals, cardio, check-ins…).
  Today shows the day's progress and next task; tapping it opens the day grouped by time of day, with
  arrows to move between days. The calendar's day detail links to the same list. Re-importing an
  edited file keeps the check marks of unchanged tasks. See [Routine CSV](#routine-csv).
- Versioned SwiftData schema with a migration plan, a store that never self-deletes on failure, and a
  JSON export of every record from Settings.

## Requirements

- **A Mac.** This is a native SwiftUI/SwiftData/HealthKit app. There is no way to install it on an iPhone
  from Windows, Linux, or an iPad — you need macOS with Xcode 16 or newer, or a rented cloud Mac.
- iPhone running iOS 17 or newer for HealthKit and real barcode testing.
- A free Apple developer account is enough for personal installation; a paid membership is not required.
- Optional: a Supabase project and USDA FoodData Central API key for remote food-name search. Manual and
  cached foods and Open Food Facts barcode lookup work without any key.

## Getting it onto your iPhone

1. `open Aurelia.xcodeproj`
2. Select the blue **Aurelia** project → the **Aurelia** app target → **Signing & Capabilities**.
3. Choose your Apple Development **Team**.
4. Change `com.example.Aurelia` to a unique bundle identifier such as `com.yourname.Aurelia`.
5. Confirm **HealthKit** appears under Signing & Capabilities. If Xcode shows it in red, remove it and
   re-add via **+ Capability → HealthKit**; `Aurelia/Aurelia.entitlements` already declares it.
6. Pick an iPhone 15/16 simulator and press **⌘R** for a first smoke test. The camera and HealthKit are
   limited there — use manual foods and sample logs.
7. For the phone: connect it (or enable wireless debugging), unlock it, select it as the run destination,
   press **⌘R**, then on the phone go to **Settings → General → VPN & Device Management** and trust your
   developer certificate.
8. HealthKit: Aurelia Settings → **Connect / refresh Apple Health**, accept the categories, return to Today.
   Health data stays on the device. A simulator will not reproduce Apple Watch workout history reliably.
9. Demo mode: Settings → **Portfolio → Demo mode**. It switches the whole app to a throwaway store;
   turning it off returns to your data untouched. **Regenerate demo data** rebuilds the sample history.
10. If you turned on demo mode in a build before September 2026, run Settings → **Your data →
    Check for old demo data** once. It finds the fixtures that build wrote into your real records and
    removes them on confirmation.

11. Routine: AirDrop or save the CSV to Files on the phone, then Settings → **Routine → Import routine
    (CSV)**. Before the first launch of the build that adds routines, run **Export all data (JSON)** on
    the old build: it is the first real schema migration (V1 → V2).

### Free Apple ID caveats

- Apps signed with a free personal team **expire after 7 days**. Re-run from Xcode to renew; the icon goes
  dead otherwise.
- A free account is limited to 3 apps installed per device and 10 new app IDs per 7 days.
- If Xcode refuses to create a provisioning profile, the HealthKit entitlement is the first thing to check.

## Supabase + USDA setup (optional)

The Edge Function is the only component that sees the USDA secret. No HealthKit data or photos are sent to it.

1. Install the [Supabase CLI](https://supabase.com/docs/guides/local-development/cli/getting-started).
2. Authenticate and connect this directory:
   ```bash
   supabase login
   supabase link --project-ref YOUR_PROJECT_REF
   ```
3. Obtain a USDA FoodData Central API key at `fdc.nal.usda.gov/api-key-signup.html`.
4. Store it remotely (never in the app):
   ```bash
   supabase secrets set USDA_API_KEY=YOUR_REAL_KEY
   ```
5. Deploy the proxy:
   ```bash
   supabase functions deploy nutrition-proxy --no-verify-jwt
   ```
   The function is intentionally public because it accepts only food search text, holds no user data, and
   lets a single-user app work without authentication. Before a public launch, add rate limiting and
   authenticated requests.
6. Copy the example config and fill in your project ref:
   ```bash
   cp Config/Secrets.xcconfig.example Config/Secrets.xcconfig
   ```
   `Config/Base.xcconfig` is already attached to both build configurations and pulls `Secrets.xcconfig` in
   with `#include?`, so no Xcode wiring is needed. The file is git-ignored, and the build still succeeds
   when it is absent — food *search* simply reports itself unavailable while manual foods, cached foods,
   and barcode lookup keep working.

## Routine CSV

One row per task. Columns can be in any order and extra columns are ignored:

| Column | Example | Notes |
|---|---|---|
| `date` | `2027-01-01` | YYYY-MM-DD. A plan day is a calendar day, so it never shifts with time zones. |
| `category` | `Oral care` | Shown as a small label on the task. |
| `time_of_day` | `After breakfast` | Groups the day. Known slots (On waking … Evening, Bedtime) are put in day order even if the file is not; unknown slots keep their place after the slot before them. |
| `title` | `Brush for 2 minutes` | Required. |
| `notes` | `Soft brush, fluoride paste.` | Optional. Two lines show; tap to expand. |

Quoted fields, commas and line breaks inside quotes, CRLF endings, and a UTF-8 byte-order mark are all
handled. An import replaces the whole plan. A check mark belongs to the task (date + category + time +
title), not the row, so editing notes or reordering rows keeps it. The file is read on the phone and
stored only in the local database. Keep personal plans out of this repository: `*.csv` is git-ignored.
To check a plan file against the parser without adding it to the repository:

```bash
ROUTINE_CSV=/path/to/plan.csv swift test --filter RoutineTests
```

The routine does not change the daily completion score. That score's weights are fixed and tested, and a
20-task checklist would swamp them.

## Privacy and offline behavior

SwiftData stores personal logs locally. Progress images are copied to the app's private Documents directory.
Health information and photos never enter nutrition requests. Workouts, manual/cached food, water,
supplements, weight, calendar, and photos remain useful offline. New USDA searches and uncached barcodes
need connectivity.

Deleting the app deletes its local database and private photos. There is no cloud sync. Use Settings →
**Export all data (JSON)** for a backup you control, and an encrypted iPhone backup for the photos.

## Tests

Platform-independent business logic is a Swift package that builds anywhere, including Linux:

```bash
swift test
```

Covers conversions, goals, no-eat-back behavior, food-by-weight macro math, completion scoring, template
history snapshots, meal totals, trends, overrides, mocks, unit-aware display, meal inference, the JSON
export format, the legacy demo-fixture matching, and the routine CSV parser and day ordering.

On macOS, the app/unit build:

```bash
xcodebuild -project Aurelia.xcodeproj -scheme Aurelia -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build test
```

The `Aurelia` scheme is shared and committed, so this works without opening Xcode first.

## Known limitations / next work

See [`KNOWN_ISSUES.md`](KNOWN_ISSUES.md) — it lists what the audit fixed, what is deliberately deferred,
and why. The short version of what is still missing: a dark-mode palette, an accessibility pass, Apple
Watch workout import, background Health delivery, restore-from-export, saved meals, and the Swift 6
migration.
