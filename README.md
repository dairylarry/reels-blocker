# Plainfeed

An iOS wrapper around instagram.com with Reels removed. Personal use.

DMs are the home surface; the Reels tab and the `/reels/` vertical feed are
blocked at the route level; a reel someone sends you in a DM still plays.

- [docs/architecture.md](docs/architecture.md) — design, decisions, and why
- [docs/RULES.md](docs/RULES.md) — what is blocked, hidden, and deliberately left alone
- [docs/selectors.md](docs/selectors.md) — verified selectors against captured DOM
- [docs/CHANGELOG.md](docs/CHANGELOG.md) — what shipped in each build
- [docs/WISHLIST.md](docs/WISHLIST.md) — v2+ ideas, captured not scheduled

## App behaviour (not rules)

Things that apply to everything equally, rather than deciding what to block:

- Opens to the DM inbox when signed in, the site root when signed out
- **Nothing autoplays** — feed and DM video both wait for a tap
- Media plays inline instead of hijacking the screen into the fullscreen player
- Everything rendered **80% monochrome** (a `backdrop-filter` overlay, chosen so
  it cannot disturb layout — see architecture §7.12)
- Login persists across relaunch and reboot
- A persistent banner at the top shows the running version and opens
  Diagnostics; it turns amber and names the rule when an assertion fails

What decides whether something is blocked or hidden is in
[docs/RULES.md](docs/RULES.md).

## Project facts

| | |
| --- | --- |
| Bundle ID | `com.barryyang.plainfeed` |
| Apple Team ID | `T3TPJL55B5` |
| Deployment target | iOS 17, iPhone only, portrait |
| Signing | Automatic |

The Team ID is not a secret — it ships inside every build and is readable from
any IPA. Credentials that must **never** be committed: App Store Connect API
keys (`.p8`), certificate exports (`.p12`), private keys, app-specific
passwords. `.gitignore` covers `reference/` (authenticated page dumps with live
CSRF tokens) and build output.

## Shipping a change

The whole loop, in order. Each step matters; the notes under each are things
that have actually gone wrong.

```sh
# 1. make the change, then check it on the simulator
./scripts/run-sim.sh

# 2. if rules changed
./scripts/test-routes.sh      # route rules (R1, R2)
./scripts/test-dom.sh         # injected rules (R3-R8), real script in jsdom

# 3. bump the version — one changelog entry = one version
./scripts/bump.sh 1.5

# 4. write the entry in docs/CHANGELOG.md
#    and update docs/RULES.md (+ its log table) if any rule changed

# 5. archive, sign and upload
TEAM_ID=T3TPJL55B5 ./scripts/testflight.sh
```

**Do not pipe `testflight.sh` through `head`.** The pipe closes, the script
takes SIGPIPE and dies mid-upload, leaving a good archive and no export. Filter
with `grep` alone, or let it run.

**If the upload half fails or gets interrupted,** the archive is still good —
re-run only the export:

```sh
xcodebuild -exportArchive -archivePath build/Plainfeed.xcarchive \
  -exportOptionsPlist ExportOptions.plist -exportPath build/export \
  -allowProvisioningUpdates
```

**Build numbers** are timestamps set automatically by the script, so they always
increase. App Store Connect rejects a repeat.

**After upload:** processing takes 5–15 minutes. Then App Store Connect →
TestFlight → Pruebas internas → `internal` → Compilaciones, and add the build if
it is not there. Turning on automatic distribution for that group, and
Automatic Updates in TestFlight on the phone, removes this step for good.

## Automatic deployment

[.github/workflows/testflight.yml](.github/workflows/testflight.yml) does two
separate things:

- **Every push to `main` runs the tests** — route rules, script syntax and rule
  behaviour. Nothing is shipped.
- **Deploying is manual.** GitHub → Actions → TestFlight → *Run workflow*. The
  tests have to pass first; a failing build is never uploaded.

Deliberately not automatic: shipping every change is more than this project
needs, and it would put a mistake on the phone without anyone choosing.
`./scripts/testflight.sh` from this Mac remains the quickest route anyway
(~3 minutes against 10–15 on GitHub's runners).

### One-time setup

It needs an App Store Connect API key, because a CI runner has no signed-in
Xcode account and cannot otherwise create a provisioning profile.

1. appstoreconnect.apple.com → **Users and Access → Integrations → App Store
   Connect API** → generate a key with the **App Manager** role.
2. Download the `.p8`. **You only get one chance** — Apple will not serve it
   again.
3. In the GitHub repo → Settings → Secrets and variables → Actions, add three
   repository secrets:

| Secret | Where it comes from |
| --- | --- |
| `ASC_KEY_ID` | shown beside the key, e.g. `2X9R4HXF34` |
| `ASC_ISSUER_ID` | the UUID at the top of the Integrations page |
| `ASC_KEY_P8` | the **entire contents** of the `.p8`, including the BEGIN/END lines |

The team ID is not a secret and defaults to `T3TPJL55B5`; override it with a
repository *variable* named `TEAM_ID` if it ever changes.

### Worth knowing

- **The version banner is the source of truth** for what is actually on the
  phone. A commit on GitHub does not mean a build was uploaded; the two drift
  whenever one happens without the other.
- Local `./scripts/testflight.sh` still works exactly as before. Without the
  `ASC_*` variables it signs with the Xcode account, as it always has.

## Running on your iPhone directly

Only needed for Web Inspector or to skip the TestFlight round trip.

1. Xcode → Settings → Accounts → sign in with the developer Apple ID.
2. Open `Plainfeed.xcodeproj` → select the **Plainfeed** target (under TARGETS,
   not PROJECT) → Signing & Capabilities → Team.
3. Connect the iPhone by cable, unlock, **Trust**.
4. On the phone: Settings → Privacy & Security → **Developer Mode** → on, then
   reboot. Without it the app installs and then refuses to launch.
5. Pick the phone as the run destination and ⌘R.

## When something breaks

Instagram changes its markup; rules go stale. There is **no kill switch** — if
the app misbehaves, use the real Instagram app until a fix ships.

**1. Get the diagnostics.** Tap the stethoscope button in the banner at the top
of the app. Tap **Copy diagnostics** and paste it somewhere useful. It
contains the version, the current URL and route decision, every premise
assertion with pass/fail, and a persisted event log. A failing assertion names
the dead assumption, which is usually the whole diagnosis.

**2. Re-capture the DOM.** Two ways, and they are not equivalent:

- **Safari Web Inspector against the app** — authoritative. Same engine, same
  UA, same session. Mac Safari → Develop → *your iPhone* → Plainfeed →
  Elements → right-click `<html>` → Copy → Outer HTML. Requires Developer Mode
  on and the phone reachable. `isInspectable = true` ships in release builds
  specifically so this works on TestFlight.
- **Chrome device mode** — convenient but only trustworthy if you override the
  user agent to iOS Safari (DevTools → ⋮ → More tools → Network conditions).
  With the default Chrome UA, Instagram serves desktop markup for some surfaces
  — the reel viewer especially. See docs/selectors.md.

**3. Save the capture to `reference/`** — gitignored, because these dumps carry
a live CSRF token and your `machine_id`. Never commit one.

**4. Skeletonise and diff:**

```sh
./scripts/skeletonize.py reference/new-capture.rtf /tmp/new.skeleton.txt
diff docs/samples/home-feed.skeleton.txt /tmp/new.skeleton.txt
```

The committed skeletons in `docs/samples/` are what the rules were written
against. The diff usually shows the change directly. Skeletons carry no text,
class names, handles or tokens — safe to commit, so update them when a surface
changes for real.

**5. Crash reports**, for native crashes only (not stale rules — those never
crash): Xcode → Window → Organizer → Crashes, symbolicated automatically since
`ExportOptions.plist` sets `uploadSymbols`. Requires Settings → Privacy &
Security → Analytics & Improvements → **Share With App Developers** on the
phone.

## Known issues

**The feed still stops early (open, as of v1.21).** Scrolling the home feed
stops after noticeably fewer than 15 posts.

Four fixes have gone in, each a real and separate bug, and the symptom
survived all of them:

| | Fixed | Still happened |
| --- | --- | --- |
| v1.14 | marks poisoned recycled cards | yes |
| v1.15–16 | stopped measuring article geometry; count posts instead | yes |
| v1.17–19 | the ease-back livelocked, restarting itself every scroll event | yes |
| v1.21 | state survived a client-side return to the feed | yes |

**The leading untested hypothesis:** `IntersectionObserver` counts posts that
were never really on screen. R7 collapses suggested cards to **1px**, and a
1px element clears a 25% visibility threshold trivially — so collapsed cards
in or near the viewport may register as "seen" the moment they are observed.
That would run the count ahead of the posts actually read and cap early.
Testing it means excluding `[data-plainfeed-collapsed]` from `notePostSeen`,
and watching whether the count tracks reality.

**What to collect next time:** the Diagnostics dump while it is happening. Two
lines decide it —

- `R8 scrolling held at the cap — N of 15 posts seen, scrollY=… of …` — if N
  is near 15 while only a few posts were actually read, the counter is
  over-counting and the hypothesis above is right.
- `R8 feed state reset: … -> / (was N posts seen)` — added in v1.21. Its
  absence on returning to the feed would mean the reset is not firing.

## Debugging with a signed-in Simulator

**This is the fastest loop by a wide margin** and it is not obvious, so it is
written down. A TestFlight round trip is ~20 minutes: archive, upload, process,
install. The Simulator loop is seconds — rebuild, reproduce, read the log.

It is also not just a toy: it reproduced two real bugs the device-only cycle
could not, including the frame change that caused the keyboard to drop.

```sh
./scripts/run-sim.sh          # build, install, launch
```

Then **sign into Instagram in the Simulator window** and use it normally.

**The software keyboard must be on**, or iOS never posts keyboard
notifications and anything keyboard-related is untestable:
Simulator → I/O → Keyboard → **Connect Hardware Keyboard, unchecked** (⇧⌘K).

### Reading the diagnostics

The app writes a full diagnostics dump to its container on every assertion
report, in DEBUG builds:

```sh
DEV=1C200CE7-7173-49B3-AFA5-A315FE80B892     # or: xcrun simctl list devices
C=$(xcrun simctl get_app_container $DEV com.barryyang.plainfeed data)
sed -n '/CURRENT PAGE/,$p' "$C/Documents/diagnostics.txt"
```

Screenshots are often worth more than the log:

```sh
xcrun simctl io $DEV screenshot /tmp/shot.png
```

### A/B flags

Each rule can be disabled at launch, which is how you isolate a cause instead
of guessing at one:

```sh
xcrun simctl launch $DEV com.barryyang.plainfeed -PlainfeedNoR7 1
```

| Flag | Effect |
| --- | --- |
| `-PlainfeedNoR7 1` | R7 off — suggested feed cards not collapsed |
| `-PlainfeedNoMono 1` | monochrome overlay off |
| `-PlainfeedNoRefresh 1` | pull-to-refresh not attached |
| `-PlainfeedRepro 1` | loads a synthetic non-scrollable page instead of Instagram (`Plainfeed/Debug/KeyboardRepro.swift`) |

**Change one variable at a time.** Two of the wrong conclusions on 2026-11-09
came from accepting a single clean run after changing something.

### What the Simulator cannot do

- **It will not raise a keyboard for a programmatic `focus()`** — iOS requires
  a real gesture. A synthetic harness can prove the page is set up correctly
  but cannot test keyboard behaviour. You need a human to tap.
- `simctl` has no tap or scroll command, so anything gesture-driven needs
  someone clicking in the Simulator window.

### Clearing the session

The Instagram session lives in the app's container on this Mac. To remove it,
uninstall the app — that takes the cookie store and the diagnostics log with
it:

```sh
xcrun simctl uninstall $DEV com.barryyang.plainfeed
```

### The method that actually worked

Three bugs on 2026-11-09 were each chased by reasoning first, and the reasoning
was wrong every time. What resolved them was **adding a measurement and
reading it**: logging the web view's frame across a keyboard session, logging
each article's geometry against the viewport. One log line ended each
argument.

If a bug survives two hypotheses, stop theorising and instrument it.

## Coming back to this after a long break

- **The Apple Developer membership is $99/year.** If it lapses, TestFlight
  builds stop working and you cannot upload. Renew before expiry.
- **Apple may be waiting on a new Program License Agreement.** If an upload
  fails with `Unable to process request - PLA Update available`, often followed
  by `No signing certificate "iOS Distribution" found`, the second error is a
  symptom of the first — Apple refuses to issue certificates until the
  agreement is accepted. The Account Holder accepts it at
  developer.apple.com/account (banner at the top) or App Store Connect →
  Business → Agreements. The archive survives, so only the export needs
  re-running afterwards.
- **Signing certificates last about a year.** If archiving fails with a signing
  error, Xcode → Settings → Accounts → Manage Certificates usually fixes it, and
  `-allowProvisioningUpdates` (already in the script) lets it regenerate.
- **TestFlight builds expire after 90 days.** An expired build just needs a new
  upload — no other work.
- **The device must stay registered** on the developer portal for archiving to
  work, because the archive is signed with a development identity before export
  re-signs it for the App Store. A new phone means registering its UDID at
  developer.apple.com → Devices.
- **Rules will have rotted.** Open the app, tap the stethoscope, read the
  assertions. That tells you what still holds before you change anything.
- **Read [docs/RULES.md](docs/RULES.md) first** — it is the short version.
  [docs/architecture.md](docs/architecture.md) has the reasoning behind every
  decision, including ones deliberately *not* taken.

## Repo layout

```
Plainfeed/
  Blocking/      Rules.swift (routes) + BlockingScript.swift (injected CSS/JS)
  Diagnostics/   DiagnosticsStore.swift, DiagnosticsView.swift
  Web/           WKWebView setup, navigation delegate, message handler
  Config/        Site.swift (URLs), AppVersion.swift
docs/            architecture, RULES, selectors, CHANGELOG, WISHLIST
docs/samples/    committed DOM skeletons (sanitised, safe)
reference/       raw captures — GITIGNORED, contains live tokens
scripts/         run-sim, testflight, bump, test-routes, skeletonize
```
