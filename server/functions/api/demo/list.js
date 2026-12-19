// GET /api/demo/list  (header x-demo-key) -> [{slug,name,url,created,duration_s,live,plays:[{ts,seconds}]}], newest first.
import { json, authed, denied, siteUrl } from './_lib.js';

export async function onRequestGet({ request, env }) {
  if (!authed(request, env)) return denied();
  const out = [];
  let cursor;
  do {
    const l = await env.DEMOS.list({ prefix: 'demo:', cursor });
    for (const k of l.keys) {
      const r = await env.DEMOS.get(k.name, 'json');
      if (!r) continue;
      const plays = [];
      const pl = await env.DEMOS.list({ prefix: `play:${r.slug}:`, limit: 200 });
      for (const p of pl.keys) { const v = await env.DEMOS.get(p.name, 'json'); if (v) plays.push({ ts: v.ts, seconds: v.seconds }); }
      plays.sort((a, b) => (a.ts < b.ts ? -1 : 1));
      out.push({ slug: r.slug, name: r.name, url: `${siteUrl(env, request)}/v/${r.slug}`, created: r.created, duration_s: r.duration_s, live: !!r.live, plays });
    }
    cursor = l.list_complete ? undefined : l.cursor;
  } while (cursor);
  out.sort((a, b) => (a.created < b.created ? 1 : -1));
  return json(out);
}
