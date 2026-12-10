import WebKit

enum BlockingScript {

    /// Name the injected script posts assertion results to.
    static let messageHandler = "plainfeed"


    /// Injected at documentStart so the CSS applies before first paint and the
    /// history hooks are installed before Instagram's router runs.
    static func userScript() -> WKUserScript {
        var prelude = ""
        if UserDefaults.standard.bool(forKey: "PlainfeedNoMono") {
            prelude += "window.__plainfeedNoMono = true;\n"
        }
        if UserDefaults.standard.bool(forKey: "PlainfeedNoR7") {
            prelude += "window.__plainfeedNoR7 = true;\n"
        }
        return WKUserScript(source: prelude + source,
                            injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    /// Href-based only — identical in every language (§5.1).
    private static let css = """
    a[href="/reels/"], a[href="/reels"] { display: none !important; }

    /* Two hide mechanisms, deliberately different.

       COLLAPSED — suppress without stopping the feed. Instagram's load-more
       trigger depends on cards participating in layout and the intersection
       tree, so `display: none` on a card severs it and the feed dies early.
       A 1px sliver stays in the flow and keeps the observer alive. */
    [data-plainfeed-collapsed] {
      height: 1px !important;
      min-height: 0 !important;
      overflow: hidden !important;
      opacity: 0 !important;
      pointer-events: none !important;
    }

    /* REMOVED — stop the feed on purpose. Used past the tranche limit, where
       severing the loader is exactly the intent. */
    [data-plainfeed-hidden] { display: none !important; }

    /* The end of the feed: a sheet in the page's own colour, shown once you
       reach the cap. Fixed, so it covers the feed without touching a single
       feed element — which is what made every earlier version fight
       Instagram's recycling.

       Background follows Instagram's own variable where it exists and the
       browser's canvas otherwise, so it is right in dark mode without knowing
       anything about their theming. Instagram's bottom bar stays clear. */
    #plainfeed-void {
      position: fixed;
      left: 0; right: 0; top: 0;
      bottom: calc(60px + env(safe-area-inset-bottom, 0px));
      background: var(--ig-primary-background, Canvas);
      display: flex;
      align-items: center;
      justify-content: center;
      opacity: 0;
      visibility: hidden;
      transition: opacity 260ms ease, visibility 0s linear 260ms;
      font: 500 17px/1.4 -apple-system, system-ui, sans-serif;
      letter-spacing: 0.2px;
      color: #8e8e8e;
      z-index: 2147483646;
      pointer-events: none;
    }
    #plainfeed-void[data-show="1"] {
      opacity: 1;
      visibility: visible;
      transition: opacity 260ms ease, visibility 0s;
    }

    /* 40% monochrome. A display setting, not a blocking rule — it decides
       nothing, it tints everything equally.
       backdrop-filter on a fixed overlay, NOT filter on <html>: a filter on an
       ancestor creates a containing block for position:fixed descendants, which
       detaches Instagram's sticky header and bottom bar from the viewport.
       This desaturates everything painted behind it and touches no layout. */
    #plainfeed-mono {
      position: fixed;
      inset: 0;
      z-index: 2147483647;
      pointer-events: none;
      -webkit-backdrop-filter: grayscale(0.8);
      backdrop-filter: grayscale(0.8);
    }
    """

    private static let source = """
    (function () {
      'use strict';

      // --- CSS, before first paint -------------------------------------
      var style = document.createElement('style');
      style.setAttribute('data-plainfeed', '1');
      style.textContent = \(jsString(css));
      (document.head || document.documentElement).appendChild(style);

      // --- monochrome overlay (display setting, not a rule) ------------
      // Appended to <body>, so it waits for one to exist.
      function mono() {
        if (window.__plainfeedNoMono) return;   // A/B switch for diagnosis
        if (document.getElementById('plainfeed-mono')) return;
        if (!document.body) return;
        var layer = document.createElement('div');
        layer.id = 'plainfeed-mono';
        layer.setAttribute('aria-hidden', 'true');
        document.body.appendChild(layer);
      }

      // --- SPA route guard ---------------------------------------------
      // Instagram is client-routed, so tapping a reel often pushes history
      // instead of producing a navigation the native delegate can see. These
      // paths are the vertical pager itself and are never legitimate.
      var BLOCKED = /^\\/reels\\/?$|^\\/reels\\/audio\\//;

      function guard() {
        try {
          if (BLOCKED.test(location.pathname)) { location.replace('/'); return; }
        } catch (e) {}
        noteRouteChange();
      }

      ['pushState', 'replaceState'].forEach(function (name) {
        var original = history[name];
        history[name] = function () {
          var result = original.apply(this, arguments);
          guard();
          return result;
        };
      });

      window.addEventListener('popstate', guard);
      guard();

      // --- Reel containment --------------------------------------------
      // Opening a reel from a DM renders the opened reel PLUS a queue of
      // recommended ones, all in the DOM — that queue is what you swipe into.
      // Measured structure (selectors.md §4):
      //
      //   <div>            viewer root
      //     <div>  1 video     <- the reel you opened
      //     <div>  14 videos   <- the up-next queue
      //
      // Removing the queue leaves exactly one reel and nothing to swipe to.
      //
      // Scope: reel-viewer videos are never inside <article>; feed videos
      // always are. That keeps this away from the feed, where hiding all but
      // the first video-bearing card would delete real posts.
      var MAX_CLIMB = 30;

      function reelItem(video) {
        if (video.closest('article')) return null;        // feed, not the viewer
        var node = video.parentElement, hops = 0;
        while (node && hops++ < MAX_CLIMB) {
          if (node.querySelector('a[href^="/reels/audio/"]')) return node;
          node = node.parentElement;
        }
        return null;
      }

      function containReels() {
        var items = [];
        var videos = document.querySelectorAll('video');
        for (var i = 0; i < videos.length; i++) {
          var item = reelItem(videos[i]);
          if (item && items.indexOf(item) === -1) items.push(item);
        }
        if (items.length < 2) return;                     // nothing to contain

        var lca = items[0];
        for (var j = 1; j < items.length; j++) {
          while (lca && !lca.contains(items[j])) lca = lca.parentElement;
        }
        if (!lca || lca === document.body || lca === document.documentElement) return;

        var keep = items[0];                              // first in document order
        var children = Array.prototype.slice.call(lca.children);
        children.forEach(function (child) {
          if (child.contains(keep)) return;
          // Only hide siblings that actually hold other reels. Without this a
          // surprising DOM shape could hide unrelated page content.
          var holdsReel = items.some(function (it) { return child.contains(it); });
          if (holdsReel) child.setAttribute('data-plainfeed-hidden', '1');
        });
      }

      // --- Premise assertions (architecture §7.6.1) --------------------
      // Each checks a CONDITIONAL, never a count: an anchor that must be
      // present, plus a claim the rule depends on. It fires only when the
      // anchor is there and the claim is false — so a quiet feed can never be
      // mistaken for a dead selector.
      function assertions() {
        var out = [];
        function add(rule, name, status, detail) {
          out.push({ rule: rule, name: name, status: status, detail: detail || '' });
        }

        // R3 — anchor: the bottom bar (holds links to / and /direct/inbox).
        //      claim: it also holds a link to /reels/.
        try {
          var home = document.querySelector('a[href="/"]');
          var inbox = document.querySelector('a[href^="/direct/inbox"]');
          var bar = null;
          if (home && inbox) {
            var n = home;
            while (n && !n.contains(inbox)) n = n.parentElement;
            bar = n;
          }
          if (!bar) {
            add('R3', 'nav bar holds /reels/ link', 'skipped', 'no nav bar on this page');
          } else {
            var link = bar.querySelector('a[href="/reels/"], a[href="/reels"]');
            add('R3', 'nav bar holds /reels/ link', link ? 'pass' : 'fail',
                link ? '' : 'bar found but no /reels/ link — href changed, tab no longer hidden');
          }
        } catch (e) { add('R3', 'nav bar holds /reels/ link', 'fail', 'threw: ' + e); }

        // R4 scope — anchor: at least one reel item detected.
        //            claim: no reel item encloses a feed card.
        //
        // The previous version asserted that EVERY video outside an <article>
        // is a reel item. That premise was simply false — a video someone
        // sends you in a DM is outside any article and is not a reel — so it
        // failed on normal use 27 times over a month. What actually matters is
        // narrower: containment must never grab something containing feed
        // cards, because that is how it would start eating the feed.
        try {
          var items = [], vids = document.querySelectorAll('video');
          for (var i = 0; i < vids.length; i++) {
            var ri = reelItem(vids[i]);
            if (ri && items.indexOf(ri) === -1) items.push(ri);
          }
          if (!items.length) {
            add('R4', 'reel items exclude feed cards', 'skipped', 'no reel items on this page');
          } else {
            var enclosing = items.filter(function (it) { return !!it.querySelector('article'); }).length;
            add('R4', 'reel items exclude feed cards', enclosing === 0 ? 'pass' : 'fail',
                enclosing === 0 ? items.length + ' item(s) checked'
                                : enclosing + ' reel item(s) enclose a feed card — containment could hide real posts');
          }
        } catch (e) { add('R4', 'reel items exclude feed cards', 'fail', 'threw: ' + e); }

        // R4 effect — anchor: 2+ reel items present.
        //             claim: exactly one survives containment.
        try {
          var items = [], vids = document.querySelectorAll('video');
          for (var j = 0; j < vids.length; j++) {
            var it = reelItem(vids[j]);
            if (it && items.indexOf(it) === -1) items.push(it);
          }
          if (items.length < 2) {
            add('R4', 'one reel survives containment', 'skipped', items.length + ' reel item(s)');
          } else {
            var visible = items.filter(function (it) {
              return !it.closest('[data-plainfeed-hidden], [data-plainfeed-collapsed]');
            }).length;
            add('R4', 'one reel survives containment', visible === 1 ? 'pass' : 'fail',
                visible === 1 ? 'of ' + items.length
                              : visible + ' of ' + items.length + ' still visible — swiping may work');
          }
        } catch (e) { add('R4', 'one reel survives containment', 'fail', 'threw: ' + e); }

        // Leak — rule-independent. Catches Reels coming back by a route no
        // rule anticipated.
        //
        // Deliberately EXACT, not a prefix match. `a[href^="/reels/"]` also
        // matches two things that are legitimately on screen:
        //   /reels/<shortcode>/   a followed account's video post in the feed,
        //                         which we keep on purpose (§4.4)
        //   /reels/audio/<id>/    audio attribution inside a reel opened from
        //                         a DM, which we allow on purpose (R2)
        // Matching those turned the banner amber during normal use. An alarm
        // that cries wolf is worse than no alarm.
        try {
          var links = document.querySelectorAll('a[href="/reels/"], a[href="/reels"]');
          var shown = 0;
          for (var k = 0; k < links.length; k++) {
            var r = links[k].getBoundingClientRect();
            if (r.width > 0 && r.height > 0) shown++;
          }
          add('screen', 'no Reels entry point visible', shown === 0 ? 'pass' : 'fail',
              shown === 0 ? '' : shown + ' visible — R3 is not hiding the tab');
        } catch (e) { add('screen', 'no Reels entry point visible', 'fail', 'threw: ' + e); }

        // R7 — anchor: feed cards present on a route where DOM rules run.
        //      claim: they expose a [role=presentation] media block, which is
        //      how the rule locates the end of a card's header.
        // Detail carries what R7 actually did, so its behaviour is visible.
        try {
          if (!domRulesAllowedHere()) {
            add('R7', 'feed cards expose a media marker', 'skipped', 'DOM rules off on this route');
          } else if (location.pathname !== '/') {
            // The premise only matters on the home feed. <article> appears on
            // other pages — the logged-out landing page has one with no
            // [role=presentation] — and asserting there produced a false
            // alarm.
            add('R7', 'feed cards expose a media marker', 'skipped', 'not the home feed');
          } else {
            var arts = document.querySelectorAll('article');
            if (document.readyState !== 'complete') {
              // Mid-load the feed has <article> elements whose media blocks
              // have not rendered yet. Asserting then produced a transient
              // false alarm.
              add('R7', 'feed cards expose a media marker', 'skipped', 'page still loading');
            } else if (!arts.length) {
              add('R7', 'feed cards expose a media marker', 'skipped', 'no feed cards — ' + suggestedState);
            } else {
              var withMedia = 0;
              for (var m = 0; m < arts.length; m++) {
                if (arts[m].querySelector('[role="presentation"]')) withMedia++;
              }
              add('R7', 'feed cards expose a media marker', withMedia > 0 ? 'pass' : 'fail',
                  withMedia > 0 ? withMedia + ' of ' + arts.length + ' — ' + suggestedState
                                : 'no card exposes [role=presentation] — rule cannot locate headers');
            }
          }
        } catch (e) { add('R7', 'feed cards expose a media marker', 'fail', 'threw: ' + e); }

        // R8 — anchor: on the home feed.
        //      claim: scrolling is held at or below the cap.
        try {
          if (!onFeed()) {
            add('R8', 'scrolling held at the cap', 'skipped', 'not the home feed');
          } else {
            // Passing whenever `capped` was too broad: it hid exactly the
            // failure worth catching, a settle that never lands. Being within
            // the slack is fine; being well beyond it means the ease-back is
            // not working. Transient overshoot no longer logs anyway, since a
            // failure must now persist across two reports.
            var y3 = Math.round(window.scrollY);
            add('R8', 'scrolling held at the cap',
                y3 <= activeLimit() + SLACK + 200 ? 'pass' : 'fail',
                seenCount + ' of ' + POST_LIMIT + ' posts seen, scrollY=' + y3 +
                ' of ' + Math.round(activeLimit()) +
                (postCapAt === null ? ' (pixel backstop)' : ' (post limit)') +
                (capped ? ' — capped' : ''));
          }
        } catch (e) { add('R8', 'scrolling held at the cap', 'fail', 'threw: ' + e); }

        return out;
      }

      function send(payload) {
        try {
          var h = window.webkit
            && window.webkit.messageHandlers
            && window.webkit.messageHandlers.\(messageHandler);
          if (h) h.postMessage(payload);
        } catch (e) {}
      }

      function report() { send({ assertions: assertions() }); }

      // --- R7: suggested (injected) feed cards -------------------------
      // The home feed mixes posts from accounts you follow with algorithmically
      // injected ones. The injected cards are the infinite-scroll hole, and
      // they are also where reels arrive in the feed — so this single rule is
      // the whole home-feed strategy (§4.4).
      //
      // Language-invariant discriminator, verified against a real capture:
      // every button in an organic card's header contains an <svg> icon (More
      // options, Like, Comment). The Follow button on an injected card is the
      // only one with TEXT and NO ICON. So:
      //
      //   hide an <article> containing a [role=button] that
      //     (a) appears BEFORE the card's [role=presentation] media block,
      //     (b) contains no <svg>, and
      //     (c) has non-empty text.
      //
      // No strings, so it behaves identically in English, Spanish and Mandarin.
      // NOTE: ads are NOT matched — their CTAs sit below the media and carry a
      // chevron <svg>. Leaving ads alone is deliberate (§7.10).
      var OVERMATCH_RATIO = 0.7;

      // RULES.md invariant: no rule may hide anything under /direct/** that is
      // not a queued reel. R4 enforces that by construction; R7 needs an
      // explicit guard, because it matches on <article> and would happily hide
      // one on the new-message screen — taking the focused recipient search
      // field with it, which drops the keyboard.
      var NO_DOM_RULES = new RegExp('^/(direct|accounts|challenge|two_factor|oauth)/');

      function domRulesAllowedHere() {
        try { return !NO_DOM_RULES.test(location.pathname); } catch (e) { return false; }
      }

      // Last R7 outcome, surfaced in its assertion so the rule's behaviour is
      // visible without flooding the event log on every mutation.
      var suggestedState = 'not run';

      function isInjected(article) {
        var media = article.querySelector('[role="presentation"]');
        if (!media) return false;                  // can't locate the header
        var buttons = article.querySelectorAll('[role="button"]');
        for (var i = 0; i < buttons.length; i++) {
          var b = buttons[i];
          // keep only buttons positioned before the media block
          var mediaFollows = b.compareDocumentPosition(media) & Node.DOCUMENT_POSITION_FOLLOWING;
          if (!mediaFollows) continue;
          if (b.querySelector('svg')) continue;    // icon button, not Follow
          // The author block is also a [role=button] holding text, and on an
          // UNVERIFIED account it carries no icon either — so without this it
          // matches and the post gets hidden. It always contains the profile
          // link; a Follow button never does. Caught by tests/dom, after every
          // organic card in the captured feed happened to be verified.
          if (b.querySelector('a, [role="link"]')) continue;
          if (!(b.textContent || '').trim()) continue;
          return true;
        }
        return false;
      }

      function hideSuggested() {
        if (window.__plainfeedNoR7) { suggestedState = 'disabled for diagnosis'; return; }
        if (!domRulesAllowedHere()) { suggestedState = 'skipped on this route'; return; }
        var articles = document.querySelectorAll('article');
        if (!articles.length) { suggestedState = 'no feed cards'; return; }
        var matches = [];
        for (var i = 0; i < articles.length; i++) {
          if (isInjected(articles[i])) matches.push(articles[i]);
        }
        // Over-match guard: hiding most of the feed means the discriminator
        // broke, not that the feed is all suggestions. Report, don't hide.
        if (articles.length >= 3 && matches.length / articles.length > OVERMATCH_RATIO) {
          suggestedState = 'over-match guard tripped: ' + matches.length + ' of ' + articles.length;
          send({ events: [{ source: 'R7', message: 'over-match guard: ' + matches.length +
                 ' of ' + articles.length + ' feed cards matched — not hiding' }] });
          return;
        }
        for (var k = 0; k < articles.length; k++) {
          mark(articles[k], 'data-plainfeed-collapsed',
               matches.indexOf(articles[k]) !== -1);
        }
        suggestedState = 'hid ' + matches.length + ' of ' + articles.length;
      }

      // Rule exceptions used to be swallowed by empty catch blocks, so a rule
      // that threw on every pass was completely invisible. Report each one,
      // but only the first time per rule per page — otherwise a rule throwing
      // on every mutation would fill the 50-entry log in seconds.
      var reportedThrows = {};

      function runRule(name, fn) {
        try {
          fn();
        } catch (e) {
          if (!reportedThrows[name]) {
            reportedThrows[name] = true;
            send({ events: [{ source: name, message: 'threw: ' + e }] });
          }
        }
      }

      // Focus-loss detection. If the element the user is typing into ends up
      // inside something we hid, we caused the keyboard to drop. This is
      // deliberately narrow — it only fires when OUR marker is on an ancestor,
      // so Instagram moving focus on its own can never trigger it.
      function focusedEditable() {
        var el = document.activeElement;
        if (!el) return null;
        var tag = el.tagName;
        if (tag === 'INPUT' || tag === 'TEXTAREA' || el.isContentEditable) return el;
        return null;
      }

      function checkFocusStolen(before) {
        if (!before) return;
        try {
          if (before.closest('[data-plainfeed-hidden]')) {
            send({ events: [{ source: 'focus', message:
              'a rule hid the focused ' + before.tagName.toLowerCase() +
              ' on ' + location.pathname + ' — this drops the keyboard' }] });
          } else if (!before.isConnected) {
            send({ events: [{ source: 'focus', message:
              'focused ' + before.tagName.toLowerCase() + ' left the DOM on ' +
              location.pathname + ' (not hidden by us)' }] });
          }
        } catch (e) {}
      }

      // --- focus instrumentation --------------------------------------
      // Diagnosing a keyboard that appears and immediately dismisses. The
      // question this answers: does the PAGE lose focus (a blur fires), or
      // does the keyboard go while focus is retained? The first means
      // something in the DOM dropped it; the second means the native side
      // resigned first responder and the page never knew.
      //
      // Only blurs within 2s of focus are logged — the immediate-dismissal
      // signature — so normal typing can't fill the log.
      var focusAt = 0, focusPath = '', focusTag = '';

      function isEditable(el) {
        if (!el) return false;
        return el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' || el.isContentEditable;
      }

      document.addEventListener('focusin', function (e) {
        if (!isEditable(e.target)) return;
        focusAt = Date.now();
        focusPath = location.pathname;
        focusTag = e.target.tagName.toLowerCase();
      }, true);

      document.addEventListener('focusout', function (e) {
        if (!isEditable(e.target) || !focusAt) return;
        var held = Date.now() - focusAt;
        focusAt = 0;
        if (held > 2000) return;                 // ordinary end of typing
        var el = e.target;
        var why = [];
        try {
          if (!el.isConnected) why.push('left the DOM');
          if (el.closest && el.closest('[data-plainfeed-hidden]')) why.push('inside something we hid');
          var r = el.getBoundingClientRect();
          if (!r.width || !r.height) why.push('zero-sized');
          if (location.pathname !== focusPath) why.push('url changed to ' + location.pathname);
          if (document.activeElement && document.activeElement !== el) {
            why.push('focus moved to ' + document.activeElement.tagName.toLowerCase());
          }
        } catch (err) { why.push('probe threw: ' + err); }
        send({ events: [{ source: 'focus', message:
          'BLUR after ' + held + 'ms on ' + focusPath + ' (' + focusTag + ') — ' +
          (why.length ? why.join('; ') : 'no DOM cause found; element still focusable') }] });
      }, true);

      // --- blank-feed diagnosis ----------------------------------------
      // Logs ONLY the problem state: scrolled down with no feed card
      // intersecting the viewport. Self-limiting, so it cannot flood the log.
      // Distinguishes "cards are here but not painting" from "the page is tall
      // and genuinely empty at this offset".
      var lastBlankLog = 0;

      function checkBlankViewport() {
        try {
          var y = window.scrollY, h = window.innerHeight;
          if (y < h) return;                       // near the top, not the case
          var arts = document.querySelectorAll('article');
          if (!arts.length) return;
          var inView = 0, tops = [], hidden = 0;
          for (var i = 0; i < arts.length; i++) {
            var r = arts[i].getBoundingClientRect();
            tops.push(Math.round(r.top + y));
            if (r.bottom > 0 && r.top < h) inView++;
            if (arts[i].hasAttribute('data-plainfeed-hidden')) hidden++;
          }
          if (inView > 0) return;                  // something is on screen
          // Reaching the end of a feed that is still loading is normal and
          // was firing constantly. A real void is a large reserved gap below
          // the last card — more than two viewports of nothing.
          var maxBottom = 0;
          for (var j = 0; j < arts.length; j++) {
            var rb = arts[j].getBoundingClientRect();
            if (rb.height > 0) maxBottom = Math.max(maxBottom, rb.bottom + y);
          }
          if (document.documentElement.scrollHeight - maxBottom < h * 2) return;
          var now = Date.now();
          if (now - lastBlankLog < 4000) return;
          lastBlankLog = now;
          tops.sort(function (a, b) { return a - b; });
          send({ events: [{ source: 'blank', message:
            'no card in viewport — scrollY=' + Math.round(y) +
            ' innerH=' + h +
            ' scrollH=' + document.documentElement.scrollHeight +
            ' cards=' + arts.length + ' (hidden ' + hidden + ')' +
            ' cardTops=[' + tops.slice(0, 3).join(',') + ' … ' + tops.slice(-2).join(',') + ']' }] });
        } catch (e) {}
      }

      var scrollTimer = null;
      window.addEventListener('scroll', function () {
        if (scrollTimer) return;
        scrollTimer = setTimeout(function () {
          scrollTimer = null;
          checkBlankViewport();
        }, 600);
      }, { passive: true });

      // --- R8: the feed is finite --------------------------------------
      // Measured from `window.scrollY` ALONE. Nothing else is read, and no
      // element is marked.
      //
      // Earlier versions measured each article's position to decide what to
      // hide. That is unworkable here for two reasons. Positions only exist
      // for visible elements, so measuring meant un-hiding first — and
      // un-hiding cards above the viewport grew the document by ~740px each
      // and threw the page back up a few posts, on every pass. And the
      // measurement itself moves: R7 collapses cards from ~740px to 1px, so
      // a fixed pixel depth covers a different number of posts depending on
      // how many suggestions happened to be collapsed above it.
      //
      // Scroll position is free to read, belongs to the browser rather than
      // to Instagram's markup, and cannot be perturbed by our own rules. It
      // measures how far you have scrolled, not what the page contains, and
      // that is the honest thing to limit.
      var SCROLL_LIMIT = 11000;   // backstop, in case counting ever stops working
      var POST_LIMIT = 15;        // what we actually want to limit
      var capped = false;

      // --- counting posts, without measuring anything ------------------
      // Counting <article> elements cannot work: Instagram recycles ~9 of
      // them however far you scroll. Counting distinct post IDs does, because
      // the key is the content rather than the element.
      //
      // IntersectionObserver reports what has actually been on screen without
      // us ever calling getBoundingClientRect — the browser computes it off
      // the main thread, so none of the forced-layout trouble applies.
      //
      // The pixel cap stays as a backstop. Identifying a post needs a link
      // selector, which is the fragile layer; if Instagram changes it we stop
      // counting, and a cap that never fires would fail toward MORE feed.
      // Whichever limit is stricter wins.
      var ID_IN_HREF = new RegExp('/(?:p|reels|reel)/([A-Za-z0-9_-]{5,})');
      var seenPosts = Object.create(null);
      var seenCount = 0;
      var postCapAt = null;
      var observed = (typeof WeakSet === 'function') ? new WeakSet() : null;
      var io = null;

      function postId(article) {
        try {
          var links = article.querySelectorAll('a[href]');
          for (var i = 0; i < links.length; i++) {
            var m = ID_IN_HREF.exec(links[i].getAttribute('href') || '');
            if (m) return m[1];
          }
        } catch (e) {}
        return null;
      }

      var oddCounts = 0;

      function notePostSeen(article) {
        var id = postId(article);
        if (!id || seenPosts[id]) return;
        seenPosts[id] = 1;
        seenCount++;

        // Leading hypothesis for the feed stopping early: posts are counted
        // that were never really read. R7 collapses suggested cards to 1px,
        // and a 1px box clears a 25% visibility threshold trivially, so a
        // collapsed card may register the moment it is observed. Log the
        // suspicious ones — short, collapsed, or outside the viewport — and
        // cap the logging so it cannot flood.
        // NOTE: no early return in here — the cap check below must still run.
        try {
          if (oddCounts < 6) {
            var r = article.getBoundingClientRect();
            var collapsed = article.hasAttribute('data-plainfeed-collapsed');
            var offscreen = r.bottom <= 0 || r.top >= window.innerHeight;
            if (collapsed || r.height < 120 || offscreen) {
              oddCounts++;
              send({ events: [{ source: 'R8', message:
                'counted #' + seenCount + ' suspiciously: h=' + Math.round(r.height) +
                ' top=' + Math.round(r.top) +
                (collapsed ? ' COLLAPSED' : '') + (offscreen ? ' OFFSCREEN' : '') }] });
            }
          }
        } catch (e) {}
        if (seenCount > POST_LIMIT && postCapAt === null) {
          postCapAt = window.scrollY;
          var arts = document.querySelectorAll('article');
          var collapsedNow = document.querySelectorAll(
            'article[data-plainfeed-collapsed]').length;
          send({ events: [{ source: 'R8', message:
            'post limit reached: ' + POST_LIMIT + ' seen, holding at ' +
            Math.round(postCapAt) + 'px — ' + arts.length + ' cards in DOM, ' +
            collapsedNow + ' collapsed, doc=' +
            document.documentElement.scrollHeight + 'px' }] });
        }
      }

      function watchPosts() {
        if (!onFeed() || typeof IntersectionObserver !== 'function') return;
        if (!io) {
          io = new IntersectionObserver(function (entries) {
            for (var i = 0; i < entries.length; i++) {
              if (entries[i].isIntersecting) notePostSeen(entries[i].target);
            }
          }, { threshold: 0.25 });
        }
        var arts = document.querySelectorAll('article');
        for (var j = 0; j < arts.length; j++) {
          if (observed && observed.has(arts[j])) continue;
          if (observed) observed.add(arts[j]);
          io.observe(arts[j]);
        }
      }

      // A fresh visit to the feed is a fresh tranche.
      //
      // The script is injected at document start, so a real page load — app
      // launch, pull-to-refresh — resets all of this. But Instagram is a
      // single-page app: leaving for DMs and coming back is client-side
      // routing with no reload and no re-injection, so without this the
      // counts, the cap position and the capped flag all survived into the
      // next visit. The second visit then started already at the limit and
      // stopped after a few posts.
      function resetFeedState() {
        seenPosts = Object.create(null);
        seenCount = 0;
        postCapAt = null;
        capped = false;
        easing = false;
        if (settleTimer) { clearTimeout(settleTimer); settleTimer = null; }
        oddCounts = 0;
        reportedStall = false;
        observed = (typeof WeakSet === 'function') ? new WeakSet() : null;
        if (io) { try { io.disconnect(); } catch (e) {} io = null; }
        var el = document.getElementById('plainfeed-void');
        if (el) el.removeAttribute('data-show');
      }

      var lastPath = null;
      try { lastPath = location.pathname; } catch (e) {}

      function noteRouteChange() {
        try {
          if (location.pathname === lastPath) return;
          var from = lastPath;
          var hadSeen = seenCount;
          var wasCapped = capped;
          lastPath = location.pathname;
          resetFeedState();
          // Logged whenever the feed is entered or left, so a tranche that
          // carried over — the bug this reset exists for — is visible rather
          // than inferred. Route changes are rare, so this cannot flood.
          if (from === '/' || location.pathname === '/') {
            send({ events: [{ source: 'R8', message:
              'feed state reset: ' + (from || '?') + ' -> ' + location.pathname +
              ' (was ' + hadSeen + ' posts seen' +
              (wasCapped ? ', capped' : '') + ')' }] });
          }
        } catch (e) {}
      }

      /** Whichever limit is stricter — so this always fails toward less feed. */
      function activeLimit() {
        return postCapAt === null ? SCROLL_LIMIT : Math.min(postCapAt, SCROLL_LIMIT);
      }

      function onFeed() {
        try { return location.pathname === '/'; } catch (e) { return false; }
      }

      // The ending: a fixed sheet in the page's own colour with a quiet line
      // in it. Fixed, so it covers the feed without touching a single feed
      // element. Instagram's bottom bar is left clear.
      function ensureVoid() {
        var el = document.getElementById('plainfeed-void');
        if (el || !document.body) return el;
        el = document.createElement('div');
        el.id = 'plainfeed-void';
        el.setAttribute('aria-hidden', 'true');
        el.textContent = "That's all.";
        document.body.appendChild(el);
        return el;
      }

      // The two feel knobs.
      //
      // SLACK is how far a gesture may carry past the limit before it is
      // brought back. It is also exactly how far the ease-back travels, so it
      // is the distance you SEE move. At 600px that was about half a post —
      // too much. iOS rubber-banding at the end of a scroll view is on the
      // order of 150px, and that is what this is tuned to.
      //
      // SETTLE is how long after the last scroll event the ease-back runs.
      // Long enough not to fight a gesture, short enough not to feel late.
      //
      // Snapping on every scroll event (the first version) fought momentum and
      // felt like a wall; easing back 600px (the second) moved the page under
      // you. The sheet covers the feed throughout either way, so nothing past
      // the limit is ever visible and the slack costs nothing but feel.
      var SLACK = 170;
      var SETTLE = 100;
      var settleTimer = null;

      // A smooth scroll FIRES SCROLL EVENTS while it animates. Without this
      // guard each one re-entered capScroll, saw itself still past the limit
      // and started a fresh animation from the current position — restarting
      // faster than it could finish. Measured in the wild: scrollY hovering
      // between 11462 and 12017 for seventy seconds, never settling. That
      // livelock is what "stuck on a post" was.
      var easing = false;

      function easeBack(limit) {
        if (easing || window.scrollY <= limit + 2) return;
        easing = true;
        try { window.scrollTo({ top: limit, behavior: 'smooth' }); }
        catch (e) { window.scrollTo(0, limit); }
        setTimeout(function () {
          easing = false;
          // If the animation was interrupted — by the page growing under it,
          // or by another gesture — finish the job outright rather than
          // leaving it stranded past the limit.
          if (window.scrollY > limit + 2) {
            try { window.scrollTo(0, limit); } catch (e) {}
          }
        }, 450);
      }

      function capScroll() {
        if (!onFeed()) return;
        try {
          var el = ensureVoid();
          if (!el) return;
          var limit = activeLimit();
          var y = window.scrollY;

          if (y > limit) {
            el.setAttribute('data-show', '1');
            if (!capped) {
              capped = true;
              send({ events: [{ source: 'R8', message: 'feed capped at ' +
                Math.round(limit) + 'px (' + seenCount + ' posts seen' +
                (postCapAt === null ? ', pixel backstop' : '') + ')' }] });
            }
            if (y > limit + SLACK) {
              // Past the slack: bring it back now rather than waiting, but
              // still smoothly — never an instant jump.
              if (settleTimer) { clearTimeout(settleTimer); settleTimer = null; }
              easeBack(limit);
              return;
            }
            if (settleTimer) clearTimeout(settleTimer);
            settleTimer = setTimeout(function () {
              settleTimer = null;
              easeBack(limit);            // the gesture is over; settle gently
            }, SETTLE);
          } else if (y < limit - 60) {
            el.removeAttribute('data-show');
          }
        } catch (e) {}
      }

      // Is the feed stopping because WE stopped it, or because Instagram
      // stopped loading? Reaching the bottom of the document while uncapped
      // means the cap is not involved at all, which would send this
      // investigation somewhere completely different. Logged once per visit.
      var reportedStall = false;

      function checkStall() {
        if (reportedStall || capped || !onFeed()) return;
        try {
          var doc = document.documentElement;
          var atBottom = window.scrollY + window.innerHeight >= doc.scrollHeight - 120;
          if (!atBottom || window.scrollY < 400) return;
          reportedStall = true;
          send({ events: [{ source: 'R8', message:
            'reached the bottom WITHOUT capping — ' + seenCount + ' posts seen, ' +
            document.querySelectorAll('article').length + ' cards, scrollY=' +
            Math.round(window.scrollY) + ' doc=' + doc.scrollHeight +
            ' — Instagram stopped loading, not us' }] });
        } catch (e) {}
      }

      window.addEventListener('scroll', function () {
        capScroll();
        checkStall();
      }, { passive: true });

      // --- marks are set to match, never cleared then recomputed --------
      // Instagram recycles ~9 <article> elements, so a mark follows the
      // ELEMENT and not the post: left alone it poisons whatever is shown in
      // that element next (v1.14).
      //
      // The first fix cleared every mark each pass and decided again. That
      // reintroduced the problem from the other side: un-collapsing cards
      // ABOVE the viewport grew the document by ~740px each, and the forced
      // layout that followed made the page jump back up a few posts, every
      // pass, forever.
      //
      // So each rule now sets its attribute to match its current decision —
      // added when it should be there, removed when it should not. An element
      // only changes state when the content inside it changed, which is
      // exactly what recycling does, and nothing is ever momentarily visible.
      function mark(el, attr, on) {
        if (on) {
          if (!el.hasAttribute(attr)) el.setAttribute(attr, '1');
        } else if (el.hasAttribute(attr)) {
          el.removeAttribute(attr);
        }
      }

      var pending = null;
      function schedule() {
        if (pending) return;
        pending = setTimeout(function () {
          pending = null;
          var focusBefore = focusedEditable();
          runRule('mono', mono);            // re-add if IG replaces <body>
          runRule('R4', containReels);
          runRule('R7', hideSuggested);
          runRule('R8', watchPosts);
          checkFocusStolen(focusBefore);
          runRule('report', report);
        }, 150);
      }

      function start() {
        runRule('mono', mono);
        runRule('R4', containReels);
        runRule('R7', hideSuggested);
        runRule('R8', watchPosts);
        runRule('report', report);
        new MutationObserver(schedule).observe(document.documentElement, {
          childList: true, subtree: true
        });
      }

      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', start);
      } else {
        start();
      }
    })();
    """

    private static func jsString(_ s: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [s])
        let json = String(data: data, encoding: .utf8)!
        return String(json.dropFirst().dropLast())   // strip the array brackets
    }
}
