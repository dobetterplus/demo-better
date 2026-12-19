// POST /api/demo/create  (header x-demo-key)  {name, duration_s} -> {slug, url}
// Makes the slug from the name (alex-rivera, alex-rivera-2, ...) and stores demo:<slug> in the DEMOS store, live:false until the video is uploaded.
import { json, authed, denied, slugify, today, bump, siteUrl } from './_lib.js';

const CREATE_CAP = 60; // per day, spam guard

export async function onRequestPost({ request, env }) {
  if (!authed(request, env)) return denied();
  let d;
  try { d = await request.json(); } catch { return json({ ok: false, error: 'bad json' }, 400); }
  const name = String(d.name || '').replace(/[\r\n\t]+/g, ' ').trim().slice(0, 80);
  if (!name) return json({ ok: false, error: 'name required' }, 400);
  const duration_s = Math.max(0, Math.min(86400, Math.round(Number(d.duration_s) || 0)));
  if (await bump(env.DEMOS, `cap:create:${today()}`) > CREATE_CAP) return json({ ok: false, error: 'daily limit' }, 429);
  const base = slugify(name);
  let slug = base;
  for (let i = 2; await env.DEMOS.get(`demo:${slug}`); i++) {
    slug = `${base}-${i}`;
    if (i > 500) return json({ ok: false, error: 'could not make a slug' }, 500);
  }
  await env.DEMOS.put(`demo:${slug}`, JSON.stringify({ slug, name, duration_s, created: new Date().toISOString(), live: false }));
  return json({ slug, url: `${siteUrl(env, request)}/v/${slug}` });
}
