// Shared helpers for the Demo Better sharing server. Not a route: no onRequest exports in this file.
// Settings come from the environment (see server/wrangler.toml and the README):
//   SITE_URL   the address of this site, like https://demos.example.com (optional; falls back to the address the request came to)
//   MEDIA_URL  the public address of your video bucket, like https://media.example.com (required)
export const MAX_VIDEO = 95 * 1024 * 1024;
export const MAX_POSTER = 5 * 1024 * 1024;

const trimSlash = s => String(s || '').replace(/\/+$/, '');
export const siteUrl = (env, request) => trimSlash(env.SITE_URL) || new URL(request.url).origin;
export const mediaUrl = env => trimSlash(env.MEDIA_URL);

export const json = (body, status = 200) => new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
export const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
export const validSlug = s => /^[a-z0-9]+(-[a-z0-9]+)*$/.test(String(s || '')) && String(s).length <= 60;

// App calls carry x-demo-key; compare without bailing at the first wrong character.
export function authed(request, env) {
  const a = request.headers.get('x-demo-key') || '', b = env.DEMO_KEY || '';
  if (!b || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}
export const denied = () => json({ ok: false, error: 'not allowed' }, 401);

export function slugify(name) {
  const s = String(name || '').normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 50).replace(/-+$/, '');
  return s || 'video';
}

export const today = () => new Date().toISOString().slice(0, 10);
export async function bump(kv, key, ttl = 60 * 60 * 48) {
  const n = parseInt(await kv.get(key) || '0', 10) + 1;
  await kv.put(key, String(n), { expirationTtl: ttl });
  return n;
}

// Take a link down: R2 objects + KV record + its play records.
export async function removeDemo(env, slug) {
  await env.DEMO_R2.delete([`demos/${slug}/video.mp4`, `demos/${slug}/poster.jpg`]);
  await env.DEMOS.delete(`demo:${slug}`);
  let cursor;
  do {
    const l = await env.DEMOS.list({ prefix: `play:${slug}:`, cursor });
    for (const k of l.keys) await env.DEMOS.delete(k.name);
    cursor = l.list_complete ? undefined : l.cursor;
  } while (cursor);
}
