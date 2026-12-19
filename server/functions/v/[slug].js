// GET /v/<slug>: the share page for one video. Rendered from the DEMOS record; 404 if missing or not live.
// Video and poster come from MEDIA_URL (your public R2 bucket) under demos/<slug>/. The page is noindex and sends no referrer.
// ?me=1 sets a flag in the owner's browser so their own views never count. Plays go to /api/demo/play.
// Optional settings: OWNER_NAME ("from Sam"), BRAND_NAME (small text at the top), CTA_URL + CTA_TEXT (a button under the video).
import { esc, validSlug, mediaUrl, siteUrl } from '../api/demo/_lib.js';

const gone = () => new Response('<!doctype html><meta charset="utf-8"><meta name="robots" content="noindex"><title>Not found</title><body style="background:#0b0f17;color:#cfd8e6;font:16px system-ui,sans-serif;display:grid;place-items:center;height:100vh;margin:0"><p>This video is no longer available.</p>', { status: 404, headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'x-robots-tag': 'noindex' } });

export async function onRequestGet({ request, params, env }) {
  const slug = String(params.slug || '');
  if (!validSlug(slug)) return gone();
  const rec = await env.DEMOS.get(`demo:${slug}`, 'json');
  if (!rec || !rec.live) return gone();
  const media = mediaUrl(env);
  if (!media) return new Response('MEDIA_URL is not set on this server. See the README in the server folder.', { status: 500, headers: { 'content-type': 'text/plain' } });
  const first = esc(String(rec.name).trim().split(/\s+/)[0]);
  const owner = esc(String(env.OWNER_NAME || '').trim());
  const title = owner ? `A video for ${first} from ${owner}` : `A video for ${first}`;
  const video = `${media}/demos/${slug}/video.mp4`, poster = `${media}/demos/${slug}/poster.jpg`;
  const site = siteUrl(env, request);
  const brand = esc(String(env.BRAND_NAME || '').trim());
  const ctaUrl = /^https?:\/\//.test(String(env.CTA_URL || '')) ? esc(env.CTA_URL) : '';
  const cta = ctaUrl ? `<a class="cta" href="${ctaUrl}">${esc(env.CTA_TEXT || 'Get in touch')}</a>` : '';
  const page = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title>
<meta name="robots" content="noindex, nofollow">
<meta name="referrer" content="no-referrer">
<meta property="og:title" content="${title}">
<meta property="og:description" content="A short video, made for you.">
<meta property="og:type" content="video.other">
<meta property="og:url" content="${site}/v/${slug}">
<meta property="og:image" content="${poster}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="${title}">
<meta name="twitter:image" content="${poster}">
<style>
*{box-sizing:border-box}
html,body{margin:0;min-height:100%}
body{background:#0b0f17;color:#e8eef8;font-family:system-ui,-apple-system,'Segoe UI',sans-serif;display:flex;flex-direction:column;align-items:center;padding:28px 20px 36px;min-height:100vh}
.brand{font-size:14px;letter-spacing:.08em;text-transform:uppercase;color:#8fa3bf;margin-bottom:22px}
h1{font-weight:600;font-size:clamp(20px,3.2vw,30px);letter-spacing:-.01em;margin:0 0 24px;text-align:center}
.stage{width:100%;max-width:1040px}
video{display:block;width:100%;max-height:72vh;background:#000;border-radius:6px;box-shadow:0 24px 70px rgba(0,0,0,.55);outline:1px solid rgba(160,190,230,.14)}
.cta{margin-top:30px;display:inline-block;background:#f5b800;color:#0b0f17;font-weight:700;font-size:16px;text-decoration:none;padding:15px 30px;border-radius:999px}
.cta:hover{filter:brightness(1.06)}
</style>
</head>
<body>
${brand ? `<div class="brand">${brand}</div>` : ''}
<h1>${title}</h1>
<div class="stage"><video id="v" controls playsinline preload="metadata" poster="${poster}" src="${video}"></video></div>
${cta}
<script>
(function () {
  var SLUG = ${JSON.stringify(slug)}, KEY = 'demoBetterMe';
  try { if (new URLSearchParams(location.search).get('me') === '1') localStorage.setItem(KEY, '1'); } catch (e) {}
  var me = false; try { me = localStorage.getItem(KEY) === '1'; } catch (e) {}
  if (me) return;                       // owner views never count
  var v = document.getElementById('v'), id = '', a = new Uint8Array(9);
  crypto.getRandomValues(a); for (var i = 0; i < a.length; i++) id += (a[i] % 36).toString(36);
  id = 'v' + id;
  var watched = 0, last = null, started = false, sent = 0, lastSend = 0;
  function send(final) {
    var s = Math.round(watched * 10) / 10;
    if (s < 3 || s === sent) return;
    sent = s; lastSend = Date.now();
    var body = JSON.stringify({ slug: SLUG, seconds: s, id: id });
    if (final && navigator.sendBeacon) { navigator.sendBeacon('/api/demo/play', body); return; }
    fetch('/api/demo/play', { method: 'POST', body: body, keepalive: true }).catch(function () {});
  }
  v.addEventListener('timeupdate', function () {
    if (v.paused || v.seeking) { last = null; return; }
    var t = v.currentTime;
    if (last !== null && t > last && t - last < 1.5) watched += t - last;
    last = t;
    if (!started && watched >= 3) { started = true; send(false); }
    else if (started && Date.now() - lastSend >= 15000) send(false);
  });
  ['pause', 'ended', 'seeking'].forEach(function (e) { v.addEventListener(e, function () { last = null; if (started) send(false); }); });
  document.addEventListener('visibilitychange', function () { if (document.visibilityState === 'hidden' && started) send(true); });
  window.addEventListener('pagehide', function () { if (started) send(true); });
})();
</script>
</body>
</html>`;
  return new Response(page, { headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'x-robots-tag': 'noindex, nofollow', 'referrer-policy': 'no-referrer' } });
}
