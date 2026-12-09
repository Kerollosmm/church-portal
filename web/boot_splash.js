var appStarted = false;
// Hide the loading screen once (fade, then remove).
function splashDone() {
  var s = document.getElementById('splash'); if (!s || s.classList.contains('gone')) return;
  // Fade out over the first content frame (its hero art fades in), then remove.
  s.classList.add('gone');
  setTimeout(function () { s.remove(); }, 600);
}
// ADR-038: Flutter's first frame no longer hides the screen by itself —
// the app says when its first real content is painted. Cap: 9 s after the
// first frame (the app then shows its fallback / loading states).
window.addEventListener('app-content-ready', function () {
  try { if (typeof performance !== 'undefined' && performance.mark) performance.mark('app-content-ready'); } catch (e) {}
});
window.addEventListener('app-content-ready', splashDone);
window.addEventListener('flutter-first-frame', function () {
  try { if (typeof performance !== 'undefined' && performance.mark) performance.mark('flutter-first-frame'); } catch (e) {}
  appStarted = true;
  // The app is up under the loading screen: it stays visible until the
  // first content paints, but no longer swallows taps and clicks.
  var sp = document.getElementById('splash'); if (sp) sp.classList.add('passthrough');
  if (window.__appContentReady) { splashDone(); return; }
  setTimeout(splashDone, 9000);
});
function attachReloadListeners(container) {
  var links = container.querySelectorAll('.splash-reload');
  for (var i = 0; i < links.length; i++) {
    links[i].addEventListener('click', function (ev) {
      ev.preventDefault();
      location.reload();
    });
  }
}
// Failure path: replace the progress indicator with a message + reload link if the
// bootstrap script fails to load or Flutter never renders a frame.
function splashFailed() {
  if (appStarted) return;
  var s = document.getElementById('splash'); if (!s) return;
  var prog = s.querySelector('.progress-track, .ring'); if (prog) prog.remove();
  var t = document.getElementById('splash-text');
  if (!t) return;
  t.className = 'splash-error';
  t.innerHTML = 'تعذّر تحميل الموقع. <a href="" class="splash-reload" style="color:#6E1C1C;font-weight:700;text-decoration:underline;">أعد المحاولة</a>' +
    '<br><span lang="en" dir="ltr" style="display:inline-block;margin-top:6px;opacity:0.85;">Could not load the site. <a href="" class="splash-reload" style="color:#6E1C1C;font-weight:700;text-decoration:underline;">Reload</a></span>';
  attachReloadListeners(t);
}
window.addEventListener('error', function (e) {
  if (!e || !e.target) return;
  if (e.target.tagName !== 'SCRIPT') return;
  if (e.target.hasAttribute('data-optional')) return;
  splashFailed();
}, true);
setTimeout(splashFailed, 30000);

// Line-break shim (ADR-037). Flutter's web engine finds line-break
// opportunities with Chrome's non-standard Intl.v8BreakIterator, which
// Chrome reports as a deprecated API (Lighthouse "Uses deprecated APIs").
// This replaces it with an implementation on top of the standard
// Intl.Segmenter (graphemes) following the UAX #14 rules that matter for
// Arabic / Latin text: break after spaces, after dashes / slashes / ZWSP,
// around CJK ideographs, mandatory breaks after newlines; never inside a
// grapheme. Remove once the engine stops calling v8BreakIterator.
(function () {
  function shouldInstallShim() {
    if (typeof Intl !== 'object') return false;
    if (typeof Intl.Segmenter !== 'function') return false;
    return 'v8BreakIterator' in Intl;
  }
  if (!shouldInstallShim()) return;

  var graphemes = new Intl.Segmenter(undefined, { granularity: 'grapheme' });
  var NL = /[\n\v\f\r\u0085\u2028\u2029]/;
  var SP = /[ \t\u1680\u2000-\u2006\u2008-\u200A\u205F\u3000]/;
  var NO_BREAK_BEFORE = /(?:\u200D|[\s)\]}!?,.:;\/\u060C\u061B\u061F\u06D4\u3001\u3002\uFF0C\uFF0E\u00BB\u203A\u2019\u201D%\u066A\u00A0\u202F\u2060\uFEFF])/;
  var BREAK_AFTER = /[\u2010\u2012\u2013\u2014\u200B\/|\u00AD]/;
  var HYPHEN = /-/;
  var CJK = /[\u2E80-\u9FFF\uAC00-\uD7AF\uF900-\uFAFF\u3040-\u30FF]/;
  var LETTER = /[\p{L}\p{N}]/u;
  var UNICODE_LETTER = /[\p{L}]/u;
  var DIGIT = /\d/;
  var OPEN_BRACKET = /[(\[{]/;
  var CLOSE_BRACKET = /[)\]}]/;

  function isNumericSlash(p, n, prev2) {
    if (p !== '/') return false;
    if (!prev2 || !DIGIT.test(n)) return false;
    return DIGIT.test(prev2);
  }

  function isBreakAfterChar(p, n) {
    if (!BREAK_AFTER.test(p)) return false;
    return p === '/' || LETTER.test(n);
  }

  function isWordHyphen(p, n, prev2) {
    if (!HYPHEN.test(p) || !prev2) return false;
    if (!UNICODE_LETTER.test(n)) return false;
    return !/\s/.test(prev2);
  }

  function isPunctuationBreak(p, n) {
    if (/[\u2026}]/.test(p)) return true;
    if (CLOSE_BRACKET.test(p) && OPEN_BRACKET.test(n)) return true;
    return /[?!]/.test(p) && LETTER.test(n);
  }

  function isBreakAfterToken(p, n, prev2) {
    if (isBreakAfterChar(p, n)) return true;
    if (isPunctuationBreak(p, n)) return true;
    return isWordHyphen(p, n, prev2);
  }

  function canSoftBreak(p, n, prev2) {
    if (SP.test(p)) return true;
    if (isNumericSlash(p, n, prev2)) return false;
    if (isBreakAfterToken(p, n, prev2)) return true;
    if (OPEN_BRACKET.test(p)) return false;
    return CJK.test(p) || CJK.test(n);
  }

  function classifyBreak(p, n, prev2) {
    if (p === '\r' && n === '\n') return 0;
    if (NL.test(p)) return 2;
    if (NL.test(n) || NO_BREAK_BEFORE.test(n)) return 0;
    return canSoftBreak(p, n, prev2) ? 1 : 0;
  }

  function collectGraphemes(text) {
    var starts = [];
    var it = graphemes.segment(text)[Symbol.iterator](), s;
    while (!(s = it.next()).done) starts.push(s.value);
    return starts;
  }

  function Shim() { this._b = [0]; this._i = 0; this._len = 0; this._hard = {}; }
  Shim.prototype.adoptText = function (text) {
    text = String(text);
    var b = [0], hard = {}, starts = collectGraphemes(text);
    for (var k = 1; k < starts.length; k++) {
      var prev = starts[k - 1].segment, next = starts[k].segment, at = starts[k].index;
      var prev2 = k > 1 ? starts[k - 2].segment : '';
      var kind = classifyBreak(prev.charAt(prev.length - 1), next.charAt(0), prev2);
      if (kind > 0) b.push(at);
      if (kind === 2) hard[at] = true;
    }
    if (text.length > 0) { b.push(text.length); hard[text.length] = true; }
    this._b = b; this._i = 0; this._len = text.length; this._hard = hard;
  };
  Shim.prototype.first = function () { this._i = 0; return this._b[0]; };
  Shim.prototype.next = function () {
    if (this._i + 1 >= this._b.length) { this._i = this._b.length; return -1; }
    this._i++; return this._b[this._i];
  };
  Shim.prototype.current = function () { return this._i < this._b.length ? this._b[this._i] : -1; };
  Shim.prototype.breakType = function () { return 'none'; };
  try {
    Object.defineProperty(Intl, 'v8BreakIterator', { value: Shim, writable: true, configurable: true, enumerable: false });
  } catch (e) {}
})();

window.flutterfire_ignore_scripts = ['messaging', 'auth'];
