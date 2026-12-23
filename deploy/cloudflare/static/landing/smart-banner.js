// The offer of the app over the site and the web reader, on a phone that has
// one to offer.
//
// On an iPhone or iPad, Safari makes it itself, from the page's
// <meta name="apple-itunes-app">: it knows whether the app is installed, and
// says Open or View. Android's browsers have nothing like it for a page, so
// this draws one there; it is off until the app is in the Play Store.
const ANDROID = { on: false, store: 'https://play.google.com/store/apps/details?id=ink.openscroll' };

(() => {
  // Chrome's own "Add to home screen" bar: the site offers the app instead.
  addEventListener('beforeinstallprompt', (event) => event.preventDefault());

  const KEY = 'openscroll.banner.closed';
  if (!ANDROID.on || !/Android/i.test(navigator.userAgent)) return;
  if (matchMedia('(display-mode: standalone)').matches) return;
  try {
    if (Date.now() - (+localStorage.getItem(KEY) || 0) < 30 * 864e5) return;
  } catch (e) {}
  const bar = document.createElement('div');
  bar.setAttribute('role', 'region');
  bar.setAttribute('aria-label', 'OpenScroll for Android');
  bar.style.cssText = 'position:sticky;top:0;z-index:2147483646;display:flex;align-items:center;gap:12px;padding:10px 12px;background:#f4f4f2;color:#000;font:14px/1.3 system-ui,sans-serif';
  bar.innerHTML = '<button type="button" aria-label="Close" style="all:unset;cursor:pointer;padding:10px;font-size:18px">×</button>'
    + '<img src="/app/icons/Icon-192.png" alt="" width="44" height="44" style="border-radius:10px">'
    + '<span style="flex:1"><b style="display:block">OpenScroll</b>Free, in Google Play</span>'
    + `<a href="${ANDROID.store}" style="padding:10px 16px;border-radius:99px;background:#000;color:#fff;font-weight:600;text-decoration:none">Get</a>`;
  bar.querySelector('button').onclick = () => {
    bar.remove();
    try { localStorage.setItem(KEY, String(Date.now())); } catch (e) {}
  };
  document.body.prepend(bar);
})();
