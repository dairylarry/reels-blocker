# Changelog

Build number is shown in the launch banner, so a build on the phone can be
identified without plugging it into Xcode.

## v1.22 — 2026-12-10 — diagnostics for the feed stopping early

**Added**, aimed at the three live hypotheses:

- **Posts counted that were never really read.** R7 collapses suggested cards
  to 1px, and a 1px box clears a 25% visibility threshold trivially, so a
  collapsed card may register the moment it is observed. Each suspicious count
  — collapsed, under 120px tall, or outside the viewport — is logged with its
  height and position. Capped at six per visit.
- **What the page looked like when the cap fired**: cards in the DOM, how many
  were collapsed, and the document height, alongside the existing position.
- **Whether it is our cap at all.** Reaching the bottom of the document while
  *uncapped* means Instagram stopped loading and the cap is not involved —
  which would move this investigation somewhere else entirely. Logged once per
  visit.

**Fixed**
- The first version of the suspicious-count logging returned early for normal
  posts, skipping the cap check below it. Caught immediately by the existing
  tests, which is what they are for.

## v1.21 — 2026-12-10 — a fresh visit to the feed is a fresh tranche

**Fixed**
- **Returning to the feed kept the previous visit's state**, so the second
  visit started already at the limit and stopped after a few posts.

  The script is injected at document start, so a real page load — app launch,
  pull-to-refresh — resets everything. But Instagram is a single-page app:
  leaving for DMs and coming back is client-side routing with **no reload and
  no re-injection**, so `seenCount`, `postCapAt` and the capped flag all
  survived. The cap stayed pinned wherever the last visit ended.

  Route changes now reset the feed state. The SPA guard already watches
  `pushState`/`replaceState`/`popstate`, so it was one hook.

**Added**
- **The reset is logged**, with where it came from and what it discarded —
  `feed state reset: /direct/inbox/ -> / (was 14 posts seen, capped)`. A
  tranche carrying over is now visible in the diagnostics rather than
  inferred. Route changes are rare, so it cannot flood the log.

**Tests**
- Two behaviours: posts are counted on the first visit, and returning to the
  feed after a client-side navigation starts from zero.

## v1.20 — 2026-12-10 — restore the signal for a stuck settle

**Fixed**
- v1.19 made R8's assertion pass whenever the feed was capped, which hid the
  one failure worth catching: an ease-back that never lands. It now fails when
  `scrollY` sits well beyond the slack, and transient overshoot is filtered by
  the persist-across-two-reports rule instead.

## v1.19 — 2026-12-10 — the settle was restarting itself

**Fixed**
- **Being stuck on a post at the feed limit.** A smooth scroll fires scroll
  events while it animates. Each one re-entered the handler, saw itself still
  past the limit, and started a **fresh** animation from the current position
  — restarting faster than it could finish.

  Measured in the diagnostics: `scrollY` hovering between 11462 and 12017 for
  **seventy seconds**, never reaching the 11000 limit. That livelock is what
  "stuck on a post" was, not the cap firing early.

  One ease-back now runs at a time, and if the animation is interrupted — by
  the page growing under it, or another gesture — it finishes outright after
  450ms rather than being left stranded past the limit.
- **R8's assertion counted the settle as a failure.** Being capped is the
  desired state; `scrollY` sitting above the limit mid-settle is transient.
  Fifteen false failures in one session. Only an *uncapped* overrun fails now.
- **Assertion failures must now persist to be logged** — two consecutive
  reports, not one. Every false alarm this project has had came from a
  condition true at rest but briefly false while loading, scrolling or
  settling. A genuinely broken rule fails every time, so nothing real is
  hidden. This is the general fix for a pattern that had been patched
  case-by-case six times.

## v1.18 — 2026-12-10 — less travel on the settle

**Changed**
- **The ease-back travelled too far.** The slack is exactly the distance you
  see move, and 600px was about half a post. Cut to **170px**, which is the
  order of iOS rubber-banding at the end of a scroll view, with the settle
  delay shortened from 160ms to 100ms.
- Past the slack it is now brought back **smoothly** rather than instantly, so
  there is no hard snap in any case.

The two feel knobs are `SLACK` and `SETTLE` in `BlockingScript.swift`, both
commented with what each one changes.

## v1.17 — 2026-12-10 — a gentler stop

**Changed**
- **Reaching the limit no longer fights your gesture.** It called `scrollTo`
  on every scroll event past the cap, which fought momentum and felt like
  hitting a wall. Now a gesture is left alone up to 600px past the limit and
  eased back with smooth scrolling 160ms after scrolling stops. Only runaway
  momentum beyond that slack is stopped outright.

  Nothing past the limit is visible either way — the sheet covers the feed
  throughout — so the slack costs nothing.
- **The sheet fades in** over 260ms rather than appearing instantly.

## v1.16 — 2026-12-10 — the cap counts posts again

**Changed**
- **R8 limits by actual posts seen — 15 — not by scroll distance.** Counting
  `<article>` elements still cannot work (Instagram recycles ~9 of them), but
  counting distinct **post IDs** does, because the key is the content rather
  than the element.

  `IntersectionObserver` reports what has actually been on screen without ever
  calling `getBoundingClientRect`: the browser computes it off the main
  thread, so none of the forced-layout trouble that caused v1.14's scroll
  jumping applies. Reading content was never the problem — measuring geometry
  was.
- **The pixel cap stays as a backstop.** Identifying a post needs a link
  selector, which is the fragile layer; if Instagram changes it we would stop
  counting, and a cap that never fires fails toward *more* feed. Whichever
  limit is stricter wins, so it always fails toward less.
- Diagnostics now report both: `12 of 15 posts seen, scrollY=8200 of 11000
  (pixel backstop)`.

**Fixed**
- `testflight.sh` died before archiving with `AUTH[@]: unbound variable`.
  macOS ships bash 3.2, where an empty array under `set -u` counts as unbound;
  the CI change in v1.14 introduced that into the archive step, which every
  local upload runs. Expanded as `${AUTH[@]+"${AUTH[@]}"}` now.

## v1.15 — 2026-12-10 — the feed cap stops measuring the page

**Fixed**
- **Scrolling a few posts down threw you back up, repeatedly.** Introduced by
  v1.14's fix. Clearing every mark each pass un-collapsed suggested cards
  *above* the viewport — ~740px each — and the forced layout that followed made
  the page jump back a few posts. Every settle did it again, so it looped.

**Changed**
- **R8 now reads `window.scrollY` and nothing else.** No article is measured
  and none is marked.

  Measuring positions was unworkable twice over. Positions exist only for
  visible elements, so measuring meant un-hiding first — and un-hiding above
  the viewport is what shoved the page up. The measurement was also unstable in
  its own right: R7 collapses cards from ~740px to 1px, so a fixed pixel depth
  covered a different number of posts depending on how many suggestions
  happened to be collapsed above it.

  Scroll position costs nothing to read, belongs to the browser rather than to
  Instagram's markup, and cannot be perturbed by our own rules. It measures how
  far you have scrolled rather than what the page contains.
- **The ending is a fixed sheet** in the page's own colour with the same quiet
  "That's all." — shown on reaching the cap, dismissed on scrolling back. Being
  fixed, it covers the feed without touching a single feed element, which is
  what made every earlier version fight Instagram's recycling.
- **R7 and R4 set their marks to match** rather than clearing and recomputing,
  so an element changes state only when the content inside it changed — which
  is exactly what recycling does — and nothing is ever momentarily visible.

**Tests**
- Six R8 behaviours replace the old ones: it marks no feed content, leaves you
  alone below the cap, holds you at it, shows and clears the ending. The
  recycling guard from v1.14 still passes.

## v1.14 — 2026-12-10 — marks no longer outlive the post they were about

**Fixed**
- **The feed stopped after a few posts and repeated them.** Instagram
  virtualises the feed — ~9 `<article>` elements recycled for different posts
  as you scroll — so a `data-plainfeed-hidden` or `-collapsed` mark followed
  the **element**, not the post. A card hidden once stayed hidden when it was
  reused to show something else, and the visible feed collapsed to whatever
  had not yet been poisoned.

  Scrolling fast appeared to bypass it because it outran the 150ms settle
  before many elements were marked.

  Every pass now clears our marks and decides again from what is on screen.
  It runs inside one synchronous settle, so nothing paints between clearing
  and re-marking, and Instagram's own observers — which fire on a later frame
  — never see the cleared state.
- **Comments sometimes not showing.** Same cause wherever Instagram renders
  them into a recycled element. A post opened at `/p/<shortcode>/` was already
  safe, and there is now a test holding that: comment rows carry "Reply" and
  "View replies (10)", which are text buttons with no icon — R7's signature.
- R8 no longer sweeps Instagram's trailing spacers. Those are recycled too, so
  marking them poisoned them the same way. Their reserved height simply
  becomes part of the blank ending, which is what it looked like regardless.

**Tests**
- Two behaviours added, both written to fail first: a recycled card must be
  re-evaluated rather than left hidden, and a post opened to read comments
  must stay visible.

## v1.13 — 2026-11-12 — behaviour tests, and a bug they caught

**Fixed**
- **R7 was hiding posts from unverified accounts you follow.** The rule matches
  a text button with no icon before the media block. On a *verified* account
  the author block carries the Verified `<svg>` and is excluded; on an
  **unverified** one it is a `[role="button"]` holding the handle with no icon
  at all — so it matched, and the post was hidden.

  Every organic card in the captured feed happened to be a verified account,
  which is why this was never observed. It is exactly the failure §4.4 exists
  to prevent: deleting posts from people you actually follow.

  The fix distinguishes them structurally — the author block always contains
  the profile link, a Follow button never does.

**Added**
- `./scripts/test-dom.sh` — behaviour tests that run the **real** script,
  extracted from `BlockingScript.swift`, against DOM fixtures in jsdom. Not a
  reimplementation: one would pass while the shipped code was broken.

  Fifteen behaviours locked, chosen as the ones whose silent failure costs
  most — R7 hiding only injected cards and *collapsing* rather than removing,
  ads left alone, R7 skipping `/direct/**`, R4 containing a reel queue while
  never touching a video sent in a DM, R8 ending the feed at the cap, and DOM
  rules staying off auth routes.

  jsdom is a test-only dependency, installed on first run; the app has no JS
  build step.

## v1.12 — 2026-11-12 — a line in the void

**Changed**
- The blank ending now carries a quiet "That's all." centred in it. The text
  sits **inside** the void rather than floating over the page, so you come
  across it by scrolling into the blank instead of having it cover the last
  post — which is what the earlier overlay did.
- Mid grey on no background, so it reads in both light and dark mode without
  knowing anything about Instagram's theming.

## v1.11 — 2026-11-12 — the feed ends in blank space

**Changed**
- **R8 no longer clamps the scroll or shows a message.** Posts past the limit
  are removed along with Instagram's trailing spacers, and about a screen and a
  half of blank space is appended — so the feed runs out instead of announcing
  itself. Preferred to the clamp on taste: nothing to design, translate or
  maintain, and the ending is starker.
- This reliably reproduces what Instagram's virtualiser used to do by accident
  when you outran it. The accident needed you to scroll fast enough; this
  always happens.
- The void sets no background, inheriting the page's own, so it stays correct
  in dark mode.
- R8's assertion changed accordingly: scrolling past the limit is now expected,
  and the claim is that no *visible* post lives beyond it.

## v1.10 — 2026-11-09 — the feed is finite (R8)

**Added**
- **R8 — the home feed ends.** About 15 posts (~11,000px of scroll), then
  scrolling clamps and a centred overlay fades in: "That's everything."
- **5-minute cooldown** on pull-to-refresh for the feed, timestamped in
  `UserDefaults` so force-quitting doesn't reset it. Attempting a refresh shows
  the same overlay treatment — "Not yet — about 4 minutes", rounded, and only
  because you asked. No countdown on screen, since a ticking timer is itself an
  attention hook.

**Fixed**
- **R7 no longer removes cards, it collapses them to 1px.** `display: none` on
  a feed card severs Instagram's load-more trigger and kills the feed early; a
  sliver keeps the observer alive.

**Findings** (selectors.md §5, architecture §7.13)
- **Instagram virtualises the feed** — ~9 `<article>` elements in the DOM at any
  depth, measured at `scrollY=22180, scrollH=25775, cards=9`. Counting cards
  therefore cannot measure posts seen, which is why the first version of R8 did
  nothing at all. The cap now measures scroll depth, a browser primitive that
  owes nothing to Instagram's markup.
- **The blank feed was never ours.** Scrolling faster than the virtualiser
  renders leaves you in reserved-but-unrendered height. Two `blank` events
  recorded `hidden 0` — nothing hidden by us, still blank. An earlier
  conclusion blaming R7 came from one clean run and was wrong. The scroll cap
  makes that region unreachable regardless.

**Diagnostics**
- Two more false alarms retuned: momentum carrying `scrollY` past the clamp is
  not a failure, and reaching the bottom of a still-loading feed is not a void.
  That is five retunes, all the same mistake — asserting a condition that holds
  at rest but is briefly false while loading or scrolling. Written up as a rule
  for new assertions in architecture §7.6.1.

## v1.9 — 2026-11-09 — keyboard fix, focus diagnostics

**Fixed**
- **The keyboard dropping in the DM recipient search.** Root cause was mine,
  introduced in v1.5: the loading `ProgressView` sat *below* the banner in a
  `VStack` inside `safeAreaInset`, so when a page finished loading the inset
  shrank by 34pt and the web view's frame grew. A frame change while an input
  is focused makes WebKit resign first responder, dropping the keyboard.

  It only bit on the new-message screen because that is the one place you tap a
  text field *while a page is still loading* — in a DM thread you type long
  after the load finished. Caught by logging the web view's frame across a
  keyboard session: `dismissed after 1694ms — frame CHANGED (402, 751) ->
  (402, 785)`. The progress bar is now an overlay on the banner, so the inset's
  height is constant.
- Opted out of SwiftUI keyboard avoidance (`.ignoresSafeArea(.keyboard)`).
  `WKWebView` manages its own keyboard insets; SwiftUI resizing it too is
  redundant and can cause the same class of frame change.
- **R7's assertion cried wolf twice more.** It now runs only on the home feed
  (`<article>` appears on other pages, including the logged-out landing page)
  and only once the page has finished loading (mid-load a feed has cards whose
  media blocks have not rendered).

**Added**
- Focus instrumentation: a blur within 2s of focus is logged with its cause —
  element removed, hidden by a rule, zero-sized, URL changed, or focus moved
  elsewhere. This is what identified the remaining failure as native rather
  than DOM-side.
- Every keyboard session is logged, not just suspicious ones. Logging only
  short dismissals made "no event" ambiguous between "fixed" and "not tested".
- Web view frame changes are logged with timestamps.
- R7's assertion detail now reports what the rule did — e.g. `4 of 4 — hid 1
  of 4`.
- `Plainfeed/Debug/KeyboardRepro.swift`, a DEBUG-only harness that loads a
  short non-scrollable page under the real base URL. It proved the page-level
  setup was sound, though it could not raise a keyboard — iOS requires a real
  gesture for that, which is why signing into the Simulator was what finally
  cracked this.

**Verified on a signed-in Simulator**
- `R3 nav bar holds /reels/ link` — PASS
- `R7 feed cards expose a media marker — 4 of 4 — hid 1 of 4` — the
  suggested-post rule hiding a real injected card
- `screen no Reels entry point visible` — PASS

## v1.8 — 2026-11-09 — scope R7, fix a month of false alarms

**Fixed**
- **R7 ran on every page, including `/direct/**`,** violating the invariant in
  RULES.md that no rule may hide anything under DMs that isn't a queued reel.
  R4 enforced that by construction; R7 had no guard at all. It now skips
  `/direct/**` and every auth route. Suspected cause of the keyboard dismissing
  instantly in the new-DM recipient search — Instagram's own site does not do
  this, so it was ours.
- **R4's scope assertion was wrong and had cried wolf 27 times over a month.**
  It claimed every `<video>` outside an `<article>` is a reel item, which is
  simply false — a video someone sends you in a DM is exactly that and is not a
  reel. Replaced with the claim that actually matters: no detected reel item
  may enclose a feed card, which is how containment would start eating the feed.
- **The R7 assertion silently never shipped in v1.7.** A string replacement
  keyed on text that an earlier rename had already changed, and it had no
  assertion guarding it, so it matched nothing and did nothing. Now present,
  and its detail reports what R7 actually did on the page.

**Added**
- **Rule exceptions are reported** instead of swallowed. Every rule ran inside
  `catch (e) {}`, so a rule throwing on every pass was completely invisible.
  Logged once per rule per page, so a repeated throw can't flood the log.
- **Focus-loss detection.** If the element you're typing into ends up inside
  something a rule hid, that is logged explicitly — "a rule hid the focused
  input, this drops the keyboard". Narrow by design: it only fires when our own
  marker is on an ancestor, so Instagram moving focus itself can't trigger it.
- **Pull-to-refresh reloads are logged**, since an unexpected reload is
  indistinguishable from a bug at the UI level — it drops the keyboard and
  resets page state.
- **Events record the build that produced them.** The log survives upgrades and
  spans weeks; without it an old entry can't be tied to the code that wrote it.
- `./scripts/check-js.sh` — extracts the JavaScript embedded in the Swift
  string, resolves the interpolations and runs `node --check`. Swift only
  validates that literal's *escapes*, never its JavaScript, so a malformed rule
  would compile and then silently do nothing on the device.

## v1.7 — 2026-10-10 — suggested feed cards hidden (R7)

**Added**
- **R7 — injected feed cards are hidden.** The home feed mixes posts from
  accounts you follow with algorithmically injected ones; the injected cards are
  the infinite-scroll hole *and* where reels arrive in the feed, so this one
  rule is the whole home-feed strategy (§4.4).

  Discriminator is structural, with no strings in it: every button in an organic
  card's header contains an `<svg>` icon, while the Follow button on an injected
  card is the only one with text and no icon. So hide an `<article>` holding a
  `[role="button"]` that precedes the `[role="presentation"]` media block,
  contains no `<svg>`, and has text. Identical behaviour in every language.

  Verified against the captured feed: 8/8 correct — both injected cards hidden,
  all organic cards kept, **both ads kept** (their CTAs sit below the media and
  carry a chevron). Leaving ads alone is deliberate (§7.10).
- **Over-match guard.** If R7 matches more than 70% of a feed of 3+ cards it
  hides nothing and reports to Diagnostics instead — that ratio means the
  discriminator broke, not that the feed is all suggestions.
- JS rules can now report events about themselves to the diagnostics log.

**Changed**
- Renamed the `leak` check to `screen — no Reels entry point visible`. "Leak"
  read like a data leak; it means Reels reaching the screen.

## v1.6 — 2026-10-10 — fix false-positive leak alarm

**Fixed**
- **The leak check fired during normal use**, turning the banner amber for no
  reason. It used a prefix match, `a[href^="/reels/"]`, which also matches two
  things that are legitimately on screen: `/reels/<shortcode>/` on a followed
  account's video post in the feed (kept on purpose, §4.4) and
  `/reels/audio/<id>/` inside a reel opened from a DM (allowed on purpose, R2).
  Narrowed to an exact match on the Reels feed link, which is the only
  unambiguous case and is exactly what R3 hides.

  This was the failure mode the whole assertion design exists to avoid: an
  alarm that cries wolf is worse than no alarm, because you learn to ignore it.
- Renamed the check to "Reels feed link not visible", and its failure detail
  now names the rule at fault (R3).

## v1.5 — 2026-10-10 — persistent banner

**Changed**
- The top banner is now **always visible** and carries a button into
  Diagnostics, replacing the two-finger long press. A hidden gesture is
  something you have to remember; the bar earns its few points by showing the
  running build and turning amber when an assertion fails.
- It sits in a `safeAreaInset` rather than an overlay, so it takes its own space
  instead of covering Instagram's header.

## v1.4 — 2026-10-10 — diagnostics page, premise assertions

**Added**
- **Diagnostics page.** Two-finger long press anywhere opens it. Read-only by
  design — not called Settings, because a page called Settings accretes toggles
  and we decided against those. Shows version and build permanently (previously
  only in a banner that faded after 4s), the current URL with its route
  classification *and the decision the rules made*, live assertion results, a
  persisted event log, and **Copy diagnostics** to the clipboard.
- **Premise assertions** (architecture §7.6.1). Each checks a conditional — an
  anchor that must be present plus a claim the rule depends on — so a quiet
  feed can never be mistaken for a dead selector:
  - `R3` nav bar present but holding no `/reels/` link → tab href changed
  - `R4` videos outside `<article>` that aren't reel items → detection confused
  - `R4` more than one reel surviving containment → swiping may work again
  - `R2` an unrecognised `/reels/` shape was allowed → Instagram added a reel
    surface we let through
  - `leak` anything linking to `/reels/` visible on screen — rule-independent,
    catches leaks from rules nobody thought to assert
- **Banner turns amber and stays** when an assertion fails, naming the rule,
  instead of fading after 4 seconds.
- **Event log**, 50 entries, persisted — a problem this morning is still there
  tonight. Only status *transitions* are logged, so it doesn't fill with every
  page load.

**Changed**
- Monochrome filter raised from 40% to **80%**.
- Each dynamic rule now runs in its own try/catch. Previously one exception
  killed every dynamic rule for the page's lifetime.

**Fixed**
- Registered the script message handler on `webView.configuration` rather than
  the original config object. `WKWebView` **copies** its configuration on init,
  so the original registration would never have fired and assertions would have
  silently never arrived.

## v1.3 — 2026-10-10 — monochrome filter, rules registry

**Added**
- **40% monochrome filter.** Implemented as a fixed, `pointer-events:none`
  overlay using `backdrop-filter: grayscale(.4)` rather than `filter` on
  `<html>` — a filter on an ancestor creates a containing block for
  `position:fixed` descendants, which would detach Instagram's sticky header
  and bottom bar. This desaturates what's painted behind it and touches no
  layout. Re-added on mutation in case Instagram replaces `<body>`.
- **[docs/RULES.md](RULES.md)** — registry of every rule in force: mechanism,
  what it matches, its premise, and which direction it fails in. To be updated
  in the same commit as any rule change.

**Changed**
- Anonymised real account handles and reel shortcodes in tracked docs. The
  selector analysis was quoting 8 accounts from the home feed, which revealed
  who the user follows; placeholders carry the same analytical value.

## v1.22 — 2026-12-10 — diagnostics for the feed stopping early

**Added**, aimed at the three live hypotheses:

- **Posts counted that were never really read.** R7 collapses suggested cards
  to 1px, and a 1px box clears a 25% visibility threshold trivially, so a
  collapsed card may register the moment it is observed. Each suspicious count
  — collapsed, under 120px tall, or outside the viewport — is logged with its
  height and position. Capped at six per visit.
- **What the page looked like when the cap fired**: cards in the DOM, how many
  were collapsed, and the document height, alongside the existing position.
- **Whether it is our cap at all.** Reaching the bottom of the document while
  *uncapped* means Instagram stopped loading and the cap is not involved —
  which would move this investigation somewhere else entirely. Logged once per
  visit.

**Fixed**
- The first version of the suspicious-count logging returned early for normal
  posts, skipping the cap check below it. Caught immediately by the existing
  tests, which is what they are for.

## v1.21 — 2026-12-10 — a fresh visit to the feed is a fresh tranche

**Fixed**
- **Returning to the feed kept the previous visit's state**, so the second
  visit started already at the limit and stopped after a few posts.

  The script is injected at document start, so a real page load — app launch,
  pull-to-refresh — resets everything. But Instagram is a single-page app:
  leaving for DMs and coming back is client-side routing with **no reload and
  no re-injection**, so `seenCount`, `postCapAt` and the capped flag all
  survived. The cap stayed pinned wherever the last visit ended.

  Route changes now reset the feed state. The SPA guard already watches
  `pushState`/`replaceState`/`popstate`, so it was one hook.

**Added**
- **The reset is logged**, with where it came from and what it discarded —
  `feed state reset: /direct/inbox/ -> / (was 14 posts seen, capped)`. A
  tranche carrying over is now visible in the diagnostics rather than
  inferred. Route changes are rare, so it cannot flood the log.

**Tests**
- Two behaviours: posts are counted on the first visit, and returning to the
  feed after a client-side navigation starts from zero.

## v1.20 — 2026-12-10 — restore the signal for a stuck settle

**Fixed**
- v1.19 made R8's assertion pass whenever the feed was capped, which hid the
  one failure worth catching: an ease-back that never lands. It now fails when
  `scrollY` sits well beyond the slack, and transient overshoot is filtered by
  the persist-across-two-reports rule instead.

## v1.19 — 2026-12-10 — the settle was restarting itself

**Fixed**
- **Being stuck on a post at the feed limit.** A smooth scroll fires scroll
  events while it animates. Each one re-entered the handler, saw itself still
  past the limit, and started a **fresh** animation from the current position
  — restarting faster than it could finish.

  Measured in the diagnostics: `scrollY` hovering between 11462 and 12017 for
  **seventy seconds**, never reaching the 11000 limit. That livelock is what
  "stuck on a post" was, not the cap firing early.

  One ease-back now runs at a time, and if the animation is interrupted — by
  the page growing under it, or another gesture — it finishes outright after
  450ms rather than being left stranded past the limit.
- **R8's assertion counted the settle as a failure.** Being capped is the
  desired state; `scrollY` sitting above the limit mid-settle is transient.
  Fifteen false failures in one session. Only an *uncapped* overrun fails now.
- **Assertion failures must now persist to be logged** — two consecutive
  reports, not one. Every false alarm this project has had came from a
  condition true at rest but briefly false while loading, scrolling or
  settling. A genuinely broken rule fails every time, so nothing real is
  hidden. This is the general fix for a pattern that had been patched
  case-by-case six times.

## v1.18 — 2026-12-10 — less travel on the settle

**Changed**
- **The ease-back travelled too far.** The slack is exactly the distance you
  see move, and 600px was about half a post. Cut to **170px**, which is the
  order of iOS rubber-banding at the end of a scroll view, with the settle
  delay shortened from 160ms to 100ms.
- Past the slack it is now brought back **smoothly** rather than instantly, so
  there is no hard snap in any case.

The two feel knobs are `SLACK` and `SETTLE` in `BlockingScript.swift`, both
commented with what each one changes.

## v1.17 — 2026-12-10 — a gentler stop

**Changed**
- **Reaching the limit no longer fights your gesture.** It called `scrollTo`
  on every scroll event past the cap, which fought momentum and felt like
  hitting a wall. Now a gesture is left alone up to 600px past the limit and
  eased back with smooth scrolling 160ms after scrolling stops. Only runaway
  momentum beyond that slack is stopped outright.

  Nothing past the limit is visible either way — the sheet covers the feed
  throughout — so the slack costs nothing.
- **The sheet fades in** over 260ms rather than appearing instantly.

## v1.16 — 2026-12-10 — the cap counts posts again

**Changed**
- **R8 limits by actual posts seen — 15 — not by scroll distance.** Counting
  `<article>` elements still cannot work (Instagram recycles ~9 of them), but
  counting distinct **post IDs** does, because the key is the content rather
  than the element.

  `IntersectionObserver` reports what has actually been on screen without ever
  calling `getBoundingClientRect`: the browser computes it off the main
  thread, so none of the forced-layout trouble that caused v1.14's scroll
  jumping applies. Reading content was never the problem — measuring geometry
  was.
- **The pixel cap stays as a backstop.** Identifying a post needs a link
  selector, which is the fragile layer; if Instagram changes it we would stop
  counting, and a cap that never fires fails toward *more* feed. Whichever
  limit is stricter wins, so it always fails toward less.
- Diagnostics now report both: `12 of 15 posts seen, scrollY=8200 of 11000
  (pixel backstop)`.

**Fixed**
- `testflight.sh` died before archiving with `AUTH[@]: unbound variable`.
  macOS ships bash 3.2, where an empty array under `set -u` counts as unbound;
  the CI change in v1.14 introduced that into the archive step, which every
  local upload runs. Expanded as `${AUTH[@]+"${AUTH[@]}"}` now.

## v1.15 — 2026-12-10 — the feed cap stops measuring the page

**Fixed**
- **Scrolling a few posts down threw you back up, repeatedly.** Introduced by
  v1.14's fix. Clearing every mark each pass un-collapsed suggested cards
  *above* the viewport — ~740px each — and the forced layout that followed made
  the page jump back a few posts. Every settle did it again, so it looped.

**Changed**
- **R8 now reads `window.scrollY` and nothing else.** No article is measured
  and none is marked.

  Measuring positions was unworkable twice over. Positions exist only for
  visible elements, so measuring meant un-hiding first — and un-hiding above
  the viewport is what shoved the page up. The measurement was also unstable in
  its own right: R7 collapses cards from ~740px to 1px, so a fixed pixel depth
  covered a different number of posts depending on how many suggestions
  happened to be collapsed above it.

  Scroll position costs nothing to read, belongs to the browser rather than to
  Instagram's markup, and cannot be perturbed by our own rules. It measures how
  far you have scrolled rather than what the page contains.
- **The ending is a fixed sheet** in the page's own colour with the same quiet
  "That's all." — shown on reaching the cap, dismissed on scrolling back. Being
  fixed, it covers the feed without touching a single feed element, which is
  what made every earlier version fight Instagram's recycling.
- **R7 and R4 set their marks to match** rather than clearing and recomputing,
  so an element changes state only when the content inside it changed — which
  is exactly what recycling does — and nothing is ever momentarily visible.

**Tests**
- Six R8 behaviours replace the old ones: it marks no feed content, leaves you
  alone below the cap, holds you at it, shows and clears the ending. The
  recycling guard from v1.14 still passes.

## v1.14 — 2026-12-10 — marks no longer outlive the post they were about

**Fixed**
- **The feed stopped after a few posts and repeated them.** Instagram
  virtualises the feed — ~9 `<article>` elements recycled for different posts
  as you scroll — so a `data-plainfeed-hidden` or `-collapsed` mark followed
  the **element**, not the post. A card hidden once stayed hidden when it was
  reused to show something else, and the visible feed collapsed to whatever
  had not yet been poisoned.

  Scrolling fast appeared to bypass it because it outran the 150ms settle
  before many elements were marked.

  Every pass now clears our marks and decides again from what is on screen.
  It runs inside one synchronous settle, so nothing paints between clearing
  and re-marking, and Instagram's own observers — which fire on a later frame
  — never see the cleared state.
- **Comments sometimes not showing.** Same cause wherever Instagram renders
  them into a recycled element. A post opened at `/p/<shortcode>/` was already
  safe, and there is now a test holding that: comment rows carry "Reply" and
  "View replies (10)", which are text buttons with no icon — R7's signature.
- R8 no longer sweeps Instagram's trailing spacers. Those are recycled too, so
  marking them poisoned them the same way. Their reserved height simply
  becomes part of the blank ending, which is what it looked like regardless.

**Tests**
- Two behaviours added, both written to fail first: a recycled card must be
  re-evaluated rather than left hidden, and a post opened to read comments
  must stay visible.

## v1.13 — 2026-11-12 — behaviour tests, and a bug they caught

**Fixed**
- **R7 was hiding posts from unverified accounts you follow.** The rule matches
  a text button with no icon before the media block. On a *verified* account
  the author block carries the Verified `<svg>` and is excluded; on an
  **unverified** one it is a `[role="button"]` holding the handle with no icon
  at all — so it matched, and the post was hidden.

  Every organic card in the captured feed happened to be a verified account,
  which is why this was never observed. It is exactly the failure §4.4 exists
  to prevent: deleting posts from people you actually follow.

  The fix distinguishes them structurally — the author block always contains
  the profile link, a Follow button never does.

**Added**
- `./scripts/test-dom.sh` — behaviour tests that run the **real** script,
  extracted from `BlockingScript.swift`, against DOM fixtures in jsdom. Not a
  reimplementation: one would pass while the shipped code was broken.

  Fifteen behaviours locked, chosen as the ones whose silent failure costs
  most — R7 hiding only injected cards and *collapsing* rather than removing,
  ads left alone, R7 skipping `/direct/**`, R4 containing a reel queue while
  never touching a video sent in a DM, R8 ending the feed at the cap, and DOM
  rules staying off auth routes.

  jsdom is a test-only dependency, installed on first run; the app has no JS
  build step.

## v1.12 — 2026-11-12 — a line in the void

**Changed**
- The blank ending now carries a quiet "That's all." centred in it. The text
  sits **inside** the void rather than floating over the page, so you come
  across it by scrolling into the blank instead of having it cover the last
  post — which is what the earlier overlay did.
- Mid grey on no background, so it reads in both light and dark mode without
  knowing anything about Instagram's theming.

## v1.11 — 2026-11-12 — the feed ends in blank space

**Changed**
- **R8 no longer clamps the scroll or shows a message.** Posts past the limit
  are removed along with Instagram's trailing spacers, and about a screen and a
  half of blank space is appended — so the feed runs out instead of announcing
  itself. Preferred to the clamp on taste: nothing to design, translate or
  maintain, and the ending is starker.
- This reliably reproduces what Instagram's virtualiser used to do by accident
  when you outran it. The accident needed you to scroll fast enough; this
  always happens.
- The void sets no background, inheriting the page's own, so it stays correct
  in dark mode.
- R8's assertion changed accordingly: scrolling past the limit is now expected,
  and the claim is that no *visible* post lives beyond it.

## v1.10 — 2026-11-09 — the feed is finite (R8)

**Added**
- **R8 — the home feed ends.** About 15 posts (~11,000px of scroll), then
  scrolling clamps and a centred overlay fades in: "That's everything."
- **5-minute cooldown** on pull-to-refresh for the feed, timestamped in
  `UserDefaults` so force-quitting doesn't reset it. Attempting a refresh shows
  the same overlay treatment — "Not yet — about 4 minutes", rounded, and only
  because you asked. No countdown on screen, since a ticking timer is itself an
  attention hook.

**Fixed**
- **R7 no longer removes cards, it collapses them to 1px.** `display: none` on
  a feed card severs Instagram's load-more trigger and kills the feed early; a
  sliver keeps the observer alive.

**Findings** (selectors.md §5, architecture §7.13)
- **Instagram virtualises the feed** — ~9 `<article>` elements in the DOM at any
  depth, measured at `scrollY=22180, scrollH=25775, cards=9`. Counting cards
  therefore cannot measure posts seen, which is why the first version of R8 did
  nothing at all. The cap now measures scroll depth, a browser primitive that
  owes nothing to Instagram's markup.
- **The blank feed was never ours.** Scrolling faster than the virtualiser
  renders leaves you in reserved-but-unrendered height. Two `blank` events
  recorded `hidden 0` — nothing hidden by us, still blank. An earlier
  conclusion blaming R7 came from one clean run and was wrong. The scroll cap
  makes that region unreachable regardless.

**Diagnostics**
- Two more false alarms retuned: momentum carrying `scrollY` past the clamp is
  not a failure, and reaching the bottom of a still-loading feed is not a void.
  That is five retunes, all the same mistake — asserting a condition that holds
  at rest but is briefly false while loading or scrolling. Written up as a rule
  for new assertions in architecture §7.6.1.

## v1.9 — 2026-11-09 — keyboard fix, focus diagnostics

**Fixed**
- **The keyboard dropping in the DM recipient search.** Root cause was mine,
  introduced in v1.5: the loading `ProgressView` sat *below* the banner in a
  `VStack` inside `safeAreaInset`, so when a page finished loading the inset
  shrank by 34pt and the web view's frame grew. A frame change while an input
  is focused makes WebKit resign first responder, dropping the keyboard.

  It only bit on the new-message screen because that is the one place you tap a
  text field *while a page is still loading* — in a DM thread you type long
  after the load finished. Caught by logging the web view's frame across a
  keyboard session: `dismissed after 1694ms — frame CHANGED (402, 751) ->
  (402, 785)`. The progress bar is now an overlay on the banner, so the inset's
  height is constant.
- Opted out of SwiftUI keyboard avoidance (`.ignoresSafeArea(.keyboard)`).
  `WKWebView` manages its own keyboard insets; SwiftUI resizing it too is
  redundant and can cause the same class of frame change.
- **R7's assertion cried wolf twice more.** It now runs only on the home feed
  (`<article>` appears on other pages, including the logged-out landing page)
  and only once the page has finished loading (mid-load a feed has cards whose
  media blocks have not rendered).

**Added**
- Focus instrumentation: a blur within 2s of focus is logged with its cause —
  element removed, hidden by a rule, zero-sized, URL changed, or focus moved
  elsewhere. This is what identified the remaining failure as native rather
  than DOM-side.
- Every keyboard session is logged, not just suspicious ones. Logging only
  short dismissals made "no event" ambiguous between "fixed" and "not tested".
- Web view frame changes are logged with timestamps.
- R7's assertion detail now reports what the rule did — e.g. `4 of 4 — hid 1
  of 4`.
- `Plainfeed/Debug/KeyboardRepro.swift`, a DEBUG-only harness that loads a
  short non-scrollable page under the real base URL. It proved the page-level
  setup was sound, though it could not raise a keyboard — iOS requires a real
  gesture for that, which is why signing into the Simulator was what finally
  cracked this.

**Verified on a signed-in Simulator**
- `R3 nav bar holds /reels/ link` — PASS
- `R7 feed cards expose a media marker — 4 of 4 — hid 1 of 4` — the
  suggested-post rule hiding a real injected card
- `screen no Reels entry point visible` — PASS

## v1.8 — 2026-11-09 — scope R7, fix a month of false alarms

**Fixed**
- **R7 ran on every page, including `/direct/**`,** violating the invariant in
  RULES.md that no rule may hide anything under DMs that isn't a queued reel.
  R4 enforced that by construction; R7 had no guard at all. It now skips
  `/direct/**` and every auth route. Suspected cause of the keyboard dismissing
  instantly in the new-DM recipient search — Instagram's own site does not do
  this, so it was ours.
- **R4's scope assertion was wrong and had cried wolf 27 times over a month.**
  It claimed every `<video>` outside an `<article>` is a reel item, which is
  simply false — a video someone sends you in a DM is exactly that and is not a
  reel. Replaced with the claim that actually matters: no detected reel item
  may enclose a feed card, which is how containment would start eating the feed.
- **The R7 assertion silently never shipped in v1.7.** A string replacement
  keyed on text that an earlier rename had already changed, and it had no
  assertion guarding it, so it matched nothing and did nothing. Now present,
  and its detail reports what R7 actually did on the page.

**Added**
- **Rule exceptions are reported** instead of swallowed. Every rule ran inside
  `catch (e) {}`, so a rule throwing on every pass was completely invisible.
  Logged once per rule per page, so a repeated throw can't flood the log.
- **Focus-loss detection.** If the element you're typing into ends up inside
  something a rule hid, that is logged explicitly — "a rule hid the focused
  input, this drops the keyboard". Narrow by design: it only fires when our own
  marker is on an ancestor, so Instagram moving focus itself can't trigger it.
- **Pull-to-refresh reloads are logged**, since an unexpected reload is
  indistinguishable from a bug at the UI level — it drops the keyboard and
  resets page state.
- **Events record the build that produced them.** The log survives upgrades and
  spans weeks; without it an old entry can't be tied to the code that wrote it.
- `./scripts/check-js.sh` — extracts the JavaScript embedded in the Swift
  string, resolves the interpolations and runs `node --check`. Swift only
  validates that literal's *escapes*, never its JavaScript, so a malformed rule
  would compile and then silently do nothing on the device.

## v1.7 — 2026-10-10 — suggested feed cards hidden (R7)

**Added**
- **R7 — injected feed cards are hidden.** The home feed mixes posts from
  accounts you follow with algorithmically injected ones; the injected cards are
  the infinite-scroll hole *and* where reels arrive in the feed, so this one
  rule is the whole home-feed strategy (§4.4).

  Discriminator is structural, with no strings in it: every button in an organic
  card's header contains an `<svg>` icon, while the Follow button on an injected
  card is the only one with text and no icon. So hide an `<article>` holding a
  `[role="button"]` that precedes the `[role="presentation"]` media block,
  contains no `<svg>`, and has text. Identical behaviour in every language.

  Verified against the captured feed: 8/8 correct — both injected cards hidden,
  all organic cards kept, **both ads kept** (their CTAs sit below the media and
  carry a chevron). Leaving ads alone is deliberate (§7.10).
- **Over-match guard.** If R7 matches more than 70% of a feed of 3+ cards it
  hides nothing and reports to Diagnostics instead — that ratio means the
  discriminator broke, not that the feed is all suggestions.
- JS rules can now report events about themselves to the diagnostics log.

**Changed**
- Renamed the `leak` check to `screen — no Reels entry point visible`. "Leak"
  read like a data leak; it means Reels reaching the screen.

## v1.6 — 2026-10-10 — fix false-positive leak alarm

**Fixed**
- **The leak check fired during normal use**, turning the banner amber for no
  reason. It used a prefix match, `a[href^="/reels/"]`, which also matches two
  things that are legitimately on screen: `/reels/<shortcode>/` on a followed
  account's video post in the feed (kept on purpose, §4.4) and
  `/reels/audio/<id>/` inside a reel opened from a DM (allowed on purpose, R2).
  Narrowed to an exact match on the Reels feed link, which is the only
  unambiguous case and is exactly what R3 hides.

  This was the failure mode the whole assertion design exists to avoid: an
  alarm that cries wolf is worse than no alarm, because you learn to ignore it.
- Renamed the check to "Reels feed link not visible", and its failure detail
  now names the rule at fault (R3).

## v1.5 — 2026-10-10 — persistent banner

**Changed**
- The top banner is now **always visible** and carries a button into
  Diagnostics, replacing the two-finger long press. A hidden gesture is
  something you have to remember; the bar earns its few points by showing the
  running build and turning amber when an assertion fails.
- It sits in a `safeAreaInset` rather than an overlay, so it takes its own space
  instead of covering Instagram's header.

## v1.4 — 2026-10-10 — diagnostics page, premise assertions

**Added**
- **Diagnostics page.** Two-finger long press anywhere opens it. Read-only by
  design — not called Settings, because a page called Settings accretes toggles
  and we decided against those. Shows version and build permanently (previously
  only in a banner that faded after 4s), the current URL with its route
  classification *and the decision the rules made*, live assertion results, a
  persisted event log, and **Copy diagnostics** to the clipboard.
- **Premise assertions** (architecture §7.6.1). Each checks a conditional — an
  anchor that must be present plus a claim the rule depends on — so a quiet
  feed can never be mistaken for a dead selector:
  - `R3` nav bar present but holding no `/reels/` link → tab href changed
  - `R4` videos outside `<article>` that aren't reel items → detection confused
  - `R4` more than one reel surviving containment → swiping may work again
  - `R2` an unrecognised `/reels/` shape was allowed → Instagram added a reel
    surface we let through
  - `leak` anything linking to `/reels/` visible on screen — rule-independent,
    catches leaks from rules nobody thought to assert
- **Banner turns amber and stays** when an assertion fails, naming the rule,
  instead of fading after 4 seconds.
- **Event log**, 50 entries, persisted — a problem this morning is still there
  tonight. Only status *transitions* are logged, so it doesn't fill with every
  page load.

**Changed**
- Monochrome filter raised from 40% to **80%**.
- Each dynamic rule now runs in its own try/catch. Previously one exception
  killed every dynamic rule for the page's lifetime.

**Fixed**
- Registered the script message handler on `webView.configuration` rather than
  the original config object. `WKWebView` **copies** its configuration on init,
  so the original registration would never have fired and assertions would have
  silently never arrived.

## v1.3 — 2026-10-10 — monochrome filter, rules registry

**Added**
- **40% monochrome filter.** A fixed, `pointer-events:none` overlay using
  `backdrop-filter: grayscale(.4)` rather than `filter` on `<html>` — a filter
  on an ancestor creates a containing block for `position:fixed` descendants,
  which would detach Instagram's sticky header and bottom bar. This desaturates
  what is painted behind it and touches no layout. Re-applied on mutation in
  case Instagram replaces `<body>`.
- **[docs/RULES.md](RULES.md)** — registry of every rule in force: mechanism,
  what it matches, its premise, and which direction it fails in. Carries a
  last-updated log, and CLAUDE.md now requires it to change in the same commit
  as any rule change.

**Changed**
- Anonymised real account handles and reel shortcodes in tracked docs. The
  selector analysis quoted 8 accounts from the home feed, which revealed who
  the user follows; placeholders carry the same analytical value.

## v1.2 — 2026-10-10 — reel swipe containment

**Added**
- **Swiping between reels is dead.** Opening a reel from a DM renders the
  opened reel *plus* a queue of ~14 recommended ones already in the DOM — that
  queue is what you were swiping into. It is now removed, leaving one reel and
  nothing to swipe to. No gesture interception needed; there was no scroll-snap
  or pager to fight, just a list to truncate.
- Scoped by `<article>`: reel-viewer videos are never inside one, feed videos
  always are. Without that guard the rule would hide all but the first
  video-bearing card in the feed, deleting real posts. Verified on both
  captures — viewer keeps 1 and drops 14, feed no-ops entirely.
- MutationObserver re-applies it as Instagram appends more to the queue.

**Notes**
- Found via a capture taken with Chrome's UA overridden to iOS Safari. The
  earlier default-Chrome capture showed a desktop modal that does not exist on
  the phone, and was unusable. See selectors.md §4.
- Assumes the opened reel is first in document order — true in the capture, and
  worth watching for.

## v1.1 — 2026-10-10 — first Reels blocking

**Added**
- **Route blocking.** `/reels/` (the vertical pager) and `/reels/audio/<id>/`
  are cancelled and redirected home.
- **One-hop reel containment at the route level.** A reel opened *from a DM*
  plays; a reel opened from another reel, or from the feed, is blocked. This is
  what stops a single shared reel becoming an entry point to the endless feed.
- **Reels tab hidden** via `a[href="/reels/"]`, injected at documentStart so it
  never paints.
- **SPA route guard.** Instagram is client-routed, so tapping a reel often
  pushes history rather than producing a navigation the native delegate can
  see. `pushState`/`replaceState`/`popstate` are hooked and blocked paths
  bounce home.
- Regression test for the route rules: `./scripts/test-routes.sh`, 17 cases
  covering the plural-prefix trap, the one-hop rule, and the auth paths that
  must never be touched.

**Not yet**
- Swiping between reels *inside* the reel viewer is not blocked — that happens
  without a URL change, so it needs the page DOM to fix. Next up.
- Suggested posts, the native tab bar, settings and the kill switch.

**Safety**
- No rule touches `/direct/**`, `/accounts/**`, `/challenge/**`, `/two_factor/**`
  or `/oauth/**`. DMs and account recovery cannot break from these rules.

## v1.0 (202610101740) — 2026-10-10

**Fixed**
- **Sending a voice note crashed the app.** Recording audio needs
  `NSMicrophoneUsageDescription`; without it iOS terminates the process the
  moment the page calls `getUserMedia`. Same class of bug the camera string was
  added defensively to prevent — the microphone was simply missed. Also added
  the `requestMediaCapturePermissionFor` delegate, without which the web view
  denies capture by default and recording fails silently even with the key.

**Added**
- `webView.isInspectable = true`. Since iOS 16.4 a WKWebView is invisible to
  Safari Web Inspector unless this is set, and it's left on in release builds
  because the maintenance story for this app is "attach the inspector and fix
  the selector".

## M1 results — verified on device 2026-10-10

Passed: login survives force-quit **and** a phone reboot; DM inbox, reading and
sending; group threads; playing videos and voice notes; sending photos. The
wrapper itself is comfortable to use, which was M1's actual question.

Found:
- Sending a voice note crashed — fixed above.
- **A single reel permalink does let you swipe to other reels.** §2.1's
  containment is therefore load-bearing, not insurance, and is the first thing
  M2 builds.
- Reel video loops at the end rather than advancing on its own — only the
  deliberate swipe escapes.

## v1.0 (202610101707) — 2026-10-10 — first TestFlight build

First working shell. **No Reels blocking yet** — that's M2. This build exists to
prove the baseline is pleasant on its own before any rules are layered on.

**Added**
- SwiftUI app hosting a single `WKWebView` over instagram.com.
- Persistent `WKWebsiteDataStore`, so login survives relaunch and reboot.
- Opens to the DM inbox when signed in; to the site root when signed out.
- Inline media playback — without it every DM video hijacks the screen into
  the fullscreen player.
- Tap to play. Nothing autoplays, including feed video.
- Pull-to-refresh and edge-swipe back/forward.
- `target="_blank"` links load in place; without this most outbound links in
  bios and DMs are silently dead.
- Custom URL schemes (`instagram://`, `fb://`) are swallowed rather than
  failing visibly — these come from "open in app" banners.
- App icon, and a launch banner showing version and build.

**Known gaps**
- No blocking of any kind, so Reels are everywhere. Expected at this stage.
- Instagram's own bottom bar is still in use; the native tab bar is M3.
- No settings, no kill switch, no markup checker — M4.

**Distribution**
- First build uploaded to TestFlight (internal only). Build numbers are
  timestamps (`YYYYMMDDHHMM`) so they always increase.
- TestFlight builds expire after 90 days.

**Notes**
- Build output is pinned to `./build` via `SYMROOT` in `scripts/run-sim.sh`.
  Without the pin, `xcodebuild -scheme` writes to DerivedData while `-target`
  writes to `./build`, which makes it easy to install a stale binary and
  "verify" a change that was never installed. This happened once already.
