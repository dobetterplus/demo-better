// POST /api/demo/play  {slug, seconds, id}  (no key: it comes from the share page itself)
// The first time a viewer (a random id made by the page) reaches 3 seconds of real playback, we save
// play:<slug>:<id> = {ts, seconds}. After that the page re-sends every ~15 seconds and we keep the largest number.
// Optional "someone is watching" email: set RESEND_API_KEY, ALERT_TO and ALERT_FROM and it sends one a day per video.
// Caps: 100 viewers per video, 20 alert emails a day.
import { json, today, bump, esc, siteUrl } from './_lib.js';

const PLAY_CAP = 100;
const ALERT_CAP = 20;

export async function onRequestPost({ request, env, waitUntil }) {
  let d; try { d = await request.json(); } catch { return json({ ok: false }, 400); }
  const slug = String(d.slug || ''), id = String(d.id || ''), seconds = Math.round(Number(d.seconds) * 10) / 10;
  if (!/^[a-z0-9-]{1,60}$/.test(slug) || !/^[A-Za-z0-9]{8,24}$/.test(id) || !(seconds >= 3)) return json({ ok: true });
  const rec = await env.DEMOS.get(`demo:${slug}`, 'json');
  if (!rec || !rec.live) return json({ ok: true });
  const sec = Math.min(seconds, (rec.duration_s || 0) + 60 || 86400);
  const key = `play:${slug}:${id}`;
  const prior = await env.DEMOS.get(key, 'json');
  if (prior) {
    if (sec > prior.seconds + 0.5) await env.DEMOS.put(key, JSON.stringify({ ...prior, seconds: sec }));
    return json({ ok: true });
  }
  const l = await env.DEMOS.list({ prefix: `play:${slug}:`, limit: PLAY_CAP });
  if (l.keys.length >= PLAY_CAP) return json({ ok: true });
  await env.DEMOS.put(key, JSON.stringify({ ts: new Date().toISOString(), seconds: sec }));

  // Watch alert: first real play of this video each day. Off unless all three settings are present.
  if (!env.RESEND_API_KEY || !env.ALERT_TO || !env.ALERT_FROM) return json({ ok: true });
  const flag = `alert:${slug}:${today()}`;
  if (await env.DEMOS.get(flag)) return json({ ok: true });
  await env.DEMOS.put(flag, '1', { expirationTtl: 60 * 60 * 48 });
  if (await bump(env.DEMOS, `cap:alert:${today()}`) <= ALERT_CAP) {
    const link = `${siteUrl(env, request)}/v/${slug}`;
    try {
      await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: { authorization: `Bearer ${env.RESEND_API_KEY}`, 'content-type': 'application/json' },
        body: JSON.stringify({
          from: env.ALERT_FROM, to: [env.ALERT_TO],
          subject: `${rec.name} is watching your video`,
          text: `${rec.name} just started your video: ${link}`,
          html: `<p>${esc(rec.name)} just started your video: <a href="${link}">${link}</a></p>`,
        }),
      });
    } catch { /* the play is already saved; the alert is best-effort */ }
  }
  return json({ ok: true });
}
