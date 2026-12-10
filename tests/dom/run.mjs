// Behaviour tests for the injected rules.
//
// These run the REAL script extracted from BlockingScript.swift against real
// DOM fixtures in jsdom. Nothing is reimplemented — a reimplementation would
// pass while the shipped code was broken, which is worse than no test.
//
//   ./scripts/test-dom.sh
import { readFileSync } from 'node:fs';
import { JSDOM } from 'jsdom';

const ROOT = new URL('../../', import.meta.url).pathname;

function extractScript() {
  const src = readFileSync(ROOT + 'Plainfeed/Blocking/BlockingScript.swift', 'utf8');
  const m = src.match(/private static let source = """\n([\s\S]*?)\n    """/);
  if (!m) throw new Error('could not find the embedded script');
  let js = m[1]
    .replace(/\\\(messageHandler\)/g, 'plainfeed')
    .replace(/\\\(jsString\(css\)\)/g, JSON.stringify(readCSS(src)))
    .replace(/\\\\/g, '\\');
  if (js.includes('\\(')) throw new Error('unresolved Swift interpolation');
  return js;
}

function readCSS(src) {
  const m = src.match(/private static let css = """\n([\s\S]*?)\n    """/);
  return m ? m[1] : '';
}

const SCRIPT = extractScript();

/** Load a fixture at a given URL, run the rules, return the document. */
async function run(fixture, url, { rects } = {}) {
  const html = readFileSync(`${ROOT}tests/dom/fixtures/${fixture}`, 'utf8');
  const dom = new JSDOM(html, { url, runScripts: 'outside-only', pretendToBeVisual: true });
  const { window } = dom;
  const events = [];
  window.webkit = { messageHandlers: { plainfeed: { postMessage: (p) => events.push(p) } } };

  // jsdom returns a zero rect for everything. Where a rule depends on
  // geometry, the fixture supplies positions explicitly.
  if (rects) {
    window.Element.prototype.getBoundingClientRect = function () {
      const r = rects(this) || {};
      const top = r.top ?? 0, height = r.height ?? 0;
      return { top, height, bottom: top + height, left: 0, right: 0, width: r.width ?? 0 };
    };
  }

  // jsdom does not implement IntersectionObserver. This stub records the
  // observed elements and exposes a way to say "this one came on screen",
  // which is what the post count depends on.
  const io = { observed: new Set(), fire: null };
  window.IntersectionObserver = class {
    constructor(cb) { io.fire = (els) => cb(els.map((t) => ({ target: t, isIntersecting: true }))); }
    observe(el) { io.observed.add(el); }
    unobserve(el) { io.observed.delete(el); }
    disconnect() { io.observed.clear(); }
  };
  window.__io = io;

  window.eval(SCRIPT);
  await new Promise((r) => setTimeout(r, 300));   // the 150ms settle, plus slack
  return { doc: window.document, window, events, io: window.__io };
}

let failed = 0;
function check(name, condition, detail = '') {
  const ok = !!condition;
  if (!ok) failed++;
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}${ok || !detail ? '' : '  — ' + detail}`);
}

const state = (el) =>
  el?.hasAttribute('data-plainfeed-hidden') ? 'removed'
  : el?.hasAttribute('data-plainfeed-collapsed') ? 'collapsed'
  : 'untouched';

// ---------------------------------------------------------------- R7 -----
{
  const { doc } = await run('feed.html', 'https://www.instagram.com/');
  const id = (x) => doc.getElementById(x);

  check('R7 hides an injected card', state(id('injected')) === 'collapsed',
        `was ${state(id('injected'))}`);

  check('R7 collapses rather than removes it', state(id('injected')) !== 'removed',
        'display:none severs Instagram pagination and ends the feed early');

  check('R7 keeps a verified organic post', state(id('organic-verified')) === 'untouched',
        `was ${state(id('organic-verified'))}`);

  check('R7 keeps an UNVERIFIED organic post', state(id('organic-plain')) === 'untouched',
        `was ${state(id('organic-plain'))} — its header has no icon, so a text` +
        ' button before the media is the author block, not a Follow button');

  check('R7 leaves ads alone', state(id('ad')) === 'untouched',
        `was ${state(id('ad'))} — blocking ads changes the ToS risk profile`);
}

// ------------------------------------------------- R7 must skip DMs ------
{
  const { doc } = await run('dm-new.html', 'https://www.instagram.com/direct/new/');
  check('R7 does not run on /direct/**',
        state(doc.getElementById('recipient-panel')) === 'untouched',
        'hiding this panel takes the focused search field with it');
}

// ---------------------------------------------------------------- R4 -----
{
  const { doc } = await run('reel-viewer.html', 'https://www.instagram.com/direct/t/1/');
  const hiddenQueue = doc.querySelectorAll('#queue [data-plainfeed-hidden], #queue[data-plainfeed-hidden]');
  check('R4 contains the reel queue', hiddenQueue.length > 0,
        'the queue behind an opened reel is what you swipe into');
  check('R4 keeps the reel you opened',
        state(doc.getElementById('opened')) === 'untouched',
        `was ${state(doc.getElementById('opened'))}`);
}

{
  const { doc } = await run('dm-thread.html', 'https://www.instagram.com/direct/t/1/');
  check('R4 never touches a video sent in a DM',
        state(doc.getElementById('friend-video')?.parentElement) === 'untouched' &&
        state(doc.getElementById('friend-video')) === 'untouched',
        'it is outside any <article> and has no audio link — not a reel');
}

// ---------------------------------------------------------------- R8 -----
{
  // R8 reads window.scrollY and nothing else. Measuring article positions is
  // what forced un-hiding, which shoved the page back up a few posts on every
  // pass. These lock it to scroll position only.
  const { doc, window } = await run('long-feed.html', 'https://www.instagram.com/');

  check('R8 marks no feed content',
        [...doc.querySelectorAll('article')].every((a) => state(a) === 'untouched'),
        'marking articles is what fought Instagram\'s recycling');

  const scrollTo = [];
  window.scrollTo = (a, b) => {
    const y = typeof a === 'object' ? a.top : b;       // eased calls pass options
    scrollTo.push(y);
    Object.defineProperty(window, 'scrollY', { value: y, configurable: true });
  };

  // Below the cap: nothing happens.
  Object.defineProperty(window, 'scrollY', { value: 5000, configurable: true });
  window.dispatchEvent(new window.Event('scroll'));
  check('R8 leaves you alone below the cap',
        scrollTo.length === 0 &&
        !doc.getElementById('plainfeed-void')?.hasAttribute('data-show'));

  // Past it: held at the cap, and the ending appears.
  // Just past the limit: left alone during the gesture, eased back after it.
  Object.defineProperty(window, 'scrollY', { value: 11100, configurable: true });
  window.dispatchEvent(new window.Event('scroll'));
  check('R8 does not fight the gesture', scrollTo.length === 0,
        'snapping on every scroll event feels like hitting a wall');
  await new Promise((r) => setTimeout(r, 250));
  check('R8 eases back once scrolling stops', scrollTo.at(-1) === 11000,
        `settled at ${scrollTo.at(-1)}`);

  // The guard against the ease-back restarting itself. A smooth scroll fires
  // scroll events; without this each one started a fresh animation and the
  // page never settled.
  {
    const before = scrollTo.length;
    Object.defineProperty(window, 'scrollY', { value: 11600, configurable: true });
    for (let i = 0; i < 8; i++) window.dispatchEvent(new window.Event('scroll'));
    check('R8 does not restart the settle on every scroll event',
          scrollTo.length - before <= 1,
          `${scrollTo.length - before} scrollTo calls from 8 events — livelock`);
  }

  // Runaway momentum is stopped outright rather than eased.
  Object.defineProperty(window, 'scrollY', { value: 11500, configurable: true });
  window.dispatchEvent(new window.Event('scroll'));
  check('R8 stops runaway momentum immediately', scrollTo.at(-1) === 11000,
        `scrolled to ${scrollTo.at(-1)}`);
  check('R8 shows the ending',
        doc.getElementById('plainfeed-void')?.hasAttribute('data-show'));
  check('R8 puts a line in the ending',
        /that's all/i.test(doc.getElementById('plainfeed-void')?.textContent ?? ''));

  // Post counting: the cap should move to wherever the 16th post was seen.
  {
    const r = await run('long-feed.html', 'https://www.instagram.com/');
    const arts = [...r.doc.querySelectorAll('article')];
    check('R8 observes feed posts for counting', r.io.observed.size === arts.length,
          `observed ${r.io.observed.size} of ${arts.length}`);

    // Give each card a distinct post id, then bring them on screen one by one.
    arts.forEach((a, i) => {
      const link = r.doc.createElement('a');
      link.setAttribute('href', `/p/SHORTCODE${i}/`);
      a.appendChild(link);
    });
    Object.defineProperty(r.window, 'scrollY', { value: 3000, configurable: true });
    r.io.fire(arts.slice(0, 15));
    r.window.dispatchEvent(new r.window.Event('scroll'));
    check('R8 does not cap at 15 posts',
          !r.doc.getElementById('plainfeed-void')?.hasAttribute('data-show'));

    r.io.fire(arts.slice(15, 16));          // the 16th
    const scrolled = [];
    r.window.scrollTo = (a, b) => scrolled.push(typeof a === 'object' ? a.top : b);
    Object.defineProperty(r.window, 'scrollY', { value: 3600, configurable: true });
    r.window.dispatchEvent(new r.window.Event('scroll'));
    await new Promise((res) => setTimeout(res, 250));
    check('R8 caps once the 16th post is seen', scrolled.at(-1) === 3000,
          `held at ${scrolled.at(-1)}, expected where the 16th appeared (3000)`);
    check('R8 shows the ending on the post limit',
          r.doc.getElementById('plainfeed-void')?.hasAttribute('data-show'));
  }

  // Scrolling back up dismisses it.
  Object.defineProperty(window, 'scrollY', { value: 4000, configurable: true });
  window.dispatchEvent(new window.Event('scroll'));
  check('R8 clears the ending when you scroll back',
        !doc.getElementById('plainfeed-void')?.hasAttribute('data-show'));
}

// ------------------------------------ returning to the feed (R8) --------
{
  // Instagram is a single-page app: leaving for DMs and coming back is
  // client-side routing with no reload, so the script is never re-injected.
  // Without an explicit reset the post count, the cap position and the capped
  // flag survive into the next visit, and the feed stops after a few posts.
  const { doc, window, events } = await run('long-feed.html', 'https://www.instagram.com/');
  const arts = [...doc.querySelectorAll('article')];
  arts.forEach((a, i) => {
    const link = doc.createElement('a');
    link.setAttribute('href', `/p/CODE${i}/`);
    a.appendChild(link);
  });

  const r8 = () => events.flatMap((e) => e.assertions ?? [])
                        .filter((a) => a.rule === 'R8').at(-1)?.detail ?? '';

  window.__io.fire(arts.slice(0, 16));          // blow past the limit
  doc.body.appendChild(doc.createElement('span'));
  await new Promise((r) => setTimeout(r, 300));
  check('returning: posts are counted on the first visit',
        /1[0-9] of 15 posts seen/.test(r8()), r8());

  window.history.pushState({}, '', '/direct/inbox/');
  window.dispatchEvent(new window.Event('popstate'));
  window.history.pushState({}, '', '/');
  window.dispatchEvent(new window.Event('popstate'));

  doc.body.appendChild(doc.createElement('span'));
  await new Promise((r) => setTimeout(r, 300));
  check('returning to the feed starts a fresh tranche',
        /\b0 of 15 posts seen/.test(r8()),
        `${r8()} — the previous visit's count carried over`);
}

// ------------------------------------------- recycled cards (R7/R8) -----
{
  // Instagram virtualises the feed: it keeps ~9 <article> elements and reuses
  // them for different posts as you scroll. A mark left on one therefore
  // follows the element, not the post — so a card hidden once stays hidden
  // when it is recycled to show something else. Symptoms: the feed stops
  // early and repeats posts.
  const { doc, window } = await run('feed.html', 'https://www.instagram.com/');
  const injected = doc.getElementById('injected');
  check('recycling: the injected card starts collapsed',
        injected.hasAttribute('data-plainfeed-collapsed'));

  // Recycle it: same element, now showing an ordinary post from someone you
  // follow. The Follow button is gone.
  injected.querySelector('[role="button"]:not([role="button"] [role="button"])');
  [...injected.querySelectorAll('[role="button"]')]
    .filter((b) => /follow/i.test(b.textContent) && !b.querySelector('svg'))
    .forEach((b) => b.remove());
  [...injected.querySelectorAll('span')]
    .filter((x) => /suggested/i.test(x.textContent)).forEach((x) => x.remove());

  // Nudge the observer and let the rules run again.
  doc.body.appendChild(doc.createElement('span'));
  await new Promise((r) => setTimeout(r, 300));

  check('recycling: a recycled card is re-evaluated, not left hidden',
        !injected.hasAttribute('data-plainfeed-collapsed') &&
        !injected.hasAttribute('data-plainfeed-hidden'),
        'the mark follows the element, so the post shown in it disappears');
}

// ------------------------------------------------- comments (R7) --------
{
  const { doc } = await run('post-detail.html', 'https://www.instagram.com/p/ABC123/');
  check('R7 does not hide a post you opened to read comments',
        state(doc.getElementById('post')) === 'untouched',
        `was ${state(doc.getElementById('post'))} — "Reply" is a text button with no icon`);
  check('comments remain readable',
        doc.querySelectorAll('#comments li').length === 2 &&
        state(doc.getElementById('comments')) === 'untouched');
}

// -------------------------------------------------------------- route ----
{
  const { doc } = await run('feed.html', 'https://www.instagram.com/accounts/login/');
  check('DOM rules do not run on auth routes',
        [...doc.querySelectorAll('article')].every((a) => state(a) === 'untouched'),
        'breaking these locks you out of the account');
}

console.log(failed === 0 ? '\nALL BEHAVIOURS LOCKED' : `\n${failed} FAILED`);
process.exit(failed ? 1 : 0);
