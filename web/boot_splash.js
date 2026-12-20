var appStarted = false;
var contentReady = typeof window !== 'undefined' && Boolean(window.__appContentReady);
var splashCapTimer = null;
function resolveSplashLang() {
  try {
    var q = typeof location !== 'undefined' && location && location.search
      ? new URLSearchParams(location.search).getAll('lang').pop()
      : null;
    if (q === 'en' || q === 'ar') return q;
    var saved = null;
    try { saved = typeof localStorage !== 'undefined' && localStorage ? localStorage.getItem('church_portal_lang') : null; } catch (e) {}
    if (saved === 'en' || saved === 'ar') return saved;
  } catch (e) {}
  return typeof document !== 'undefined' && document && document.documentElement && document.documentElement.lang === 'en'
    ? 'en'
    : 'ar';
}
function applySplashLocale() {
  if (typeof document === 'undefined' || !document || !document.getElementById) return;
  if (resolveSplashLang() !== 'en') return;
  var s = document.getElementById('splash');
  if (!s) return;
  if (s.setAttribute) {
    s.setAttribute('dir', 'ltr');
    s.setAttribute('lang', 'en');
  } else {
    s.dir = 'ltr';
    s.lang = 'en';
  }
  var h = document.getElementById('splash-title') || (s.querySelector ? s.querySelector('h1') : null);
  if (h) h.textContent = 'St. Maximus & Domadius and St. Moses the Black Church';
  var t = document.getElementById('splash-text');
  if (t) t.textContent = 'Loading…';
}
applySplashLocale();
// Hide the loading screen once (fade, then remove).
function splashDone() {
  if (splashCapTimer !== null && typeof clearTimeout === 'function') {
    clearTimeout(splashCapTimer);
    splashCapTimer = null;
  }
  var s = document.getElementById('splash'); if (!s || s.classList.contains('gone')) return;
  // Fade out over the first content frame (its hero art fades in), then remove.
  s.classList.add('gone');
  setTimeout(function () { s.remove(); }, 220);
}
// ADR-038: Flutter's first frame no longer hides the screen by itself —
// the app says when its first real content is painted, and we never remove
// #splash before Flutter has also rasterized its first frame (prevents a
// blank canvas flash). Cap: 9 s after the first frame.
window.addEventListener('app-content-ready', function () {
  try { if (typeof performance !== 'undefined' && performance.mark) performance.mark('app-content-ready'); } catch (e) {}
  contentReady = true;
  if (appStarted) splashDone();
});
window.addEventListener('flutter-first-frame', function () {
  try { if (typeof performance !== 'undefined' && performance.mark) performance.mark('flutter-first-frame'); } catch (e) {}
  appStarted = true;
  // The app is up under the loading screen: it stays visible until the
  // first content paints, but no longer swallows taps and clicks.
  var sp = document.getElementById('splash'); if (sp) sp.classList.add('passthrough');
  if (contentReady || window.__appContentReady) { splashDone(); return; }
  splashCapTimer = setTimeout(splashDone, 9000);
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
  t.innerHTML = '<span lang="ar" dir="rtl">تعذّر تحميل الموقع. <a href="" class="splash-reload" style="color:#6E1C1C;font-weight:700;text-decoration:underline;">أعد المحاولة</a></span>' +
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
// This replaces it with a single-pass UTF-16 code-unit scanner following
// the UAX #14 rules that matter for Arabic / Latin / CJK text: break after
// spaces, after dashes / slashes / ZWSP, around CJK ideographs, mandatory
// breaks after newlines; never inside a grapheme cluster. Remove once the
// engine stops calling v8BreakIterator.
(function () {
  function shouldInstallShim() {
    if (typeof Intl !== 'object' || !Intl) return false;
    return 'v8BreakIterator' in Intl;
  }
  if (!shouldInstallShim()) return;

  var F_NL = 1;
  var F_SP = 2;
  var F_WS = 4;
  var F_NBB = 8;
  var F_BA = 16;
  var F_DIGIT = 32;
  var F_ALPHA = 64;
  var F_OPEN = 128;
  var F_CLOSE = 256;

  function markCodes(tbl, str, flag) {
    for (var i = 0; i < str.length; i++) tbl[str.charCodeAt(i)] |= flag;
  }

  function markRange(tbl, from, to, flag) {
    for (var c = from; c <= to; c++) tbl[c] |= flag;
  }

  function buildAsciiTable() {
    var tbl = new Uint16Array(128);
    markRange(tbl, 0x0A, 0x0D, F_NL | F_WS | F_NBB);
    markCodes(tbl, ' \t', F_SP | F_WS | F_NBB);
    markCodes(tbl, ')]}!?,.:;/%', F_NBB);
    markCodes(tbl, '/|', F_BA);
    markRange(tbl, 0x30, 0x39, F_DIGIT);
    markRange(tbl, 0x41, 0x5A, F_ALPHA);
    markRange(tbl, 0x61, 0x7A, F_ALPHA);
    markCodes(tbl, '([{', F_OPEN);
    markCodes(tbl, ')]}', F_CLOSE);
    return tbl;
  }

  var ASCII = buildAsciiTable();
  var NON_ASCII_SP = new Set([
    0x1680, 0x2000, 0x2001, 0x2002, 0x2003, 0x2004,
    0x2005, 0x2006, 0x2008, 0x2009, 0x200A, 0x205F, 0x3000,
  ]);
  var NON_ASCII_WS = new Set([
    0x00A0, 0x1680, 0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005,
    0x2006, 0x2007, 0x2008, 0x2009, 0x200A, 0x2028, 0x2029, 0x202F,
    0x205F, 0x3000, 0xFEFF,
  ]);
  var NON_ASCII_NBB = new Set([
    0x00A0, 0x00BB, 0x060C, 0x061B, 0x061F, 0x066A, 0x06D4,
    0x1680, 0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005,
    0x2006, 0x2007, 0x2008, 0x2009, 0x200A, 0x200D, 0x2019,
    0x201D, 0x2028, 0x2029, 0x202F, 0x203A, 0x205F, 0x2060,
    0x3000, 0x3001, 0x3002, 0xFEFF, 0xFF0C, 0xFF0E,
  ]);
  var NON_ASCII_BA = new Set([0x00AD, 0x200B, 0x2010, 0x2012, 0x2013, 0x2014]);
  var COMBINING_RANGES = [
    0x0300, 0x036F,
    0x0610, 0x061A,
    0x0670, 0x0670,
    0x06D6, 0x06DC,
    0x06DF, 0x06E4,
    0x06E7, 0x06E8,
    0x06EA, 0x06ED,
    0x1AB0, 0x1AFF,
    0x1DC0, 0x1DFF,
    0x20D0, 0x20FF,
    0xFE00, 0xFE0F,
    0xFE20, 0xFE2F,
  ];
  var LETTER_RE = /[\p{L}\p{N}]/u;
  var UNICODE_LETTER_RE = /[\p{L}]/u;

  function inRanges(c, ranges) {
    for (var i = 0; i < ranges.length; i += 2) {
      if (c < ranges[i]) return false;
      if (c <= ranges[i + 1]) return true;
    }
    return false;
  }

  function isNewline(c) {
    if (c < 128) return (ASCII[c] & F_NL) !== 0;
    if (c === 0x0085) return true;
    return c === 0x2028 || c === 0x2029;
  }

  function isSpace(c) {
    if (c < 128) return (ASCII[c] & F_SP) !== 0;
    if (c < 0x1680) return false;
    return NON_ASCII_SP.has(c);
  }

  function isWhitespace(c) {
    if (c < 128) return (ASCII[c] & F_WS) !== 0;
    if (c < 0x00A0) return false;
    return NON_ASCII_WS.has(c);
  }

  function isNoBreakBefore(c) {
    if (c < 128) return (ASCII[c] & F_NBB) !== 0;
    if (c >= 0x0620 && c <= 0x065F) return false;
    if (c >= 0x0670 && c <= 0x06D3) return false;
    return NON_ASCII_NBB.has(c);
  }

  function isExtend(c) {
    if (c < 0x0300) return false;
    if (c >= 0x0620 && c <= 0x064A) return false;
    if (c >= 0x064B && c <= 0x065F) return true;
    if (c >= 0xDC00 && c <= 0xDFFF) return true;
    return inRanges(c, COMBINING_RANGES);
  }

  function isArabicLetter(c) {
    if (c >= 0x0620 && c <= 0x064A) return true;
    return c >= 0x0671 && c <= 0x06D3;
  }

  function isLetterOrDigit(text, i, c) {
    if (c < 128) return (ASCII[c] & (F_ALPHA | F_DIGIT)) !== 0;
    if (isArabicLetter(c)) return true;
    if (c >= 0x0660 && c <= 0x0669) return true;
    return LETTER_RE.test(text.charAt(i));
  }

  function isUnicodeLetter(text, i, c) {
    if (c < 128) return (ASCII[c] & F_ALPHA) !== 0;
    if (isArabicLetter(c)) return true;
    return UNICODE_LETTER_RE.test(text.charAt(i));
  }

  function isCjk(c) {
    if (c < 0x2E80) return false;
    if (c <= 0x9FFF) return true;
    if (c >= 0xAC00 && c <= 0xD7AF) return true;
    return c >= 0xF900 && c <= 0xFAFF;
  }

  function isBreakAfterCode(c) {
    if (c < 128) return (ASCII[c] & F_BA) !== 0;
    if (c === 0x00AD) return true;
    if (c < 0x200B || c > 0x2014) return false;
    return NON_ASCII_BA.has(c);
  }

  function isNumericSlash(text, i, pc, nc) {
    if (pc !== 0x2F || i < 2) return false;
    if (nc >= 128 || (ASCII[nc] & F_DIGIT) === 0) return false;
    var p2 = text.charCodeAt(i - 2);
    return p2 < 128 && (ASCII[p2] & F_DIGIT) !== 0;
  }

  function isBreakAfterChar(text, i, pc, nc) {
    if (!isBreakAfterCode(pc)) return false;
    return pc === 0x2F || isLetterOrDigit(text, i, nc);
  }

  function isWordHyphen(text, i, pc, nc) {
    if (pc !== 0x2D || i < 2) return false;
    if (!isUnicodeLetter(text, i, nc)) return false;
    return !isWhitespace(text.charCodeAt(i - 2));
  }

  function isCloseBeforeOpen(pc, nc) {
    if (pc >= 128 || nc >= 128) return false;
    return (ASCII[pc] & F_CLOSE) !== 0 && (ASCII[nc] & F_OPEN) !== 0;
  }

  function isPunctuationBreak(text, i, pc, nc) {
    if (pc === 0x2026 || pc === 0x7D) return true;
    if (isCloseBeforeOpen(pc, nc)) return true;
    if (pc === 0x3F || pc === 0x21) return isLetterOrDigit(text, i, nc);
    return false;
  }

  function isBreakAfterToken(text, i, pc, nc) {
    if (isBreakAfterChar(text, i, pc, nc)) return true;
    if (isPunctuationBreak(text, i, pc, nc)) return true;
    return isWordHyphen(text, i, pc, nc);
  }

  function canSoftBreak(text, i, pc, nc) {
    if (isSpace(pc)) return true;
    if (isNumericSlash(text, i, pc, nc)) return false;
    if (isBreakAfterToken(text, i, pc, nc)) return true;
    if (pc < 128 && (ASCII[pc] & F_OPEN) !== 0) return false;
    return isCjk(pc) || isCjk(nc);
  }

  function shouldBreakAt(text, i, pc, nc) {
    if (pc === 0x0D && nc === 0x0A) return false;
    if (isNewline(pc)) return true;
    if (isExtend(nc)) return false;
    if (isNewline(nc) || isNoBreakBefore(nc)) return false;
    return canSoftBreak(text, i, pc, nc);
  }

  function Shim() { this._b = [0]; this._i = 0; this._len = 0; }
  Shim.prototype.adoptText = function (text) {
    text = String(text);
    var len = text.length;
    var b = [0];
    for (var i = 1; i < len; i++) {
      if (shouldBreakAt(text, i, text.charCodeAt(i - 1), text.charCodeAt(i))) {
        b.push(i);
      }
    }
    if (len > 0) b.push(len);
    this._b = b; this._i = 0; this._len = len;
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

window.flutterfire_ignore_scripts = ['messaging', 'auth', 'app_check'];

// Prevent FlutterFire's App Check ensurePluginInitialized hook from auto-activating
// when another /ask tab writes provider keys to shared localStorage after boot_prefs.js
// ran, while firebase-app-check.js is still deferred.
function isDeferredAppCheckKey(key) {
  if (typeof key !== 'string') return false;
  return key.indexOf('FlutterFire-') === 0 && key.indexOf('-recaptcha') > 0;
}

function installDeferredAppCheckGuard() {
  try {
    if (typeof Storage !== 'function' || !Storage.prototype) return;
    var origGetItem = Storage.prototype.getItem;
    if (typeof origGetItem !== 'function') return;
    Storage.prototype.getItem = function (key) {
      if (!window.firebase_app_check && isDeferredAppCheckKey(key)) return null;
      return origGetItem.call(this, key);
    };
  } catch (e) {}
}
installDeferredAppCheckGuard();
