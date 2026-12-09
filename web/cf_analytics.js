// ADR-130: Privacy-light cookieless visitor measurement (Cloudflare Web Analytics).
// Loaded off the critical path (on window load) ONLY on the canonical production host
// (maximos-domadios-church.web.app) when CF_WEB_ANALYTICS_TOKEN is injected at build time
// into <meta name="cf-web-analytics-token"> and the initial route is not /admin.
(function () {
  var meta = document.querySelector && document.querySelector('meta[name="cf-web-analytics-token"]');
  var token = meta ? (meta.getAttribute('content') || '') : '';
  if (!token || token.indexOf('__') !== -1 || !/^[a-f0-9]{16,64}$/i.test(token)) return;
  var host = (location.hostname || '').toLowerCase();
  if (host !== 'maximos-domadios-church.web.app') return;
  var path = (location.pathname || '/').toLowerCase();
  var hash = (location.hash || '').toLowerCase();
  if (path === '/admin' || path.indexOf('/admin/') === 0 || hash === '#/admin' || hash.indexOf('#/admin/') === 0 || hash.indexOf('#/admin?') === 0) return;
  function loadBeacon() {
    if (document.getElementById('cf-web-analytics-beacon')) return;
    var s = document.createElement('script');
    s.id = 'cf-web-analytics-beacon';
    s.defer = true;
    s.setAttribute('fetchpriority', 'low');
    s.src = 'https://static.cloudflareinsights.com/beacon.min.js';
    s.setAttribute('data-cf-beacon', JSON.stringify({ token: token }));
    s.setAttribute('data-optional', '1');
    (document.body || document.head || document.documentElement).appendChild(s);
  }
  if (document.readyState === 'complete') {
    loadBeacon();
  } else {
    window.addEventListener('load', loadBeacon, { once: true });
  }
})();
