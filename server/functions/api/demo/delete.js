// POST /api/demo/delete  (header x-demo-key)  {slug}  -> takes the link down. Same as DELETE /api/demo/<slug>.
import { json, authed, denied, validSlug, removeDemo } from './_lib.js';

export async function onRequestPost({ request, env }) {
  if (!authed(request, env)) return denied();
  let d; try { d = await request.json(); } catch { return json({ ok: false }, 400); }
  if (!validSlug(d.slug)) return json({ ok: false, error: 'bad slug' }, 400);
  await removeDemo(env, d.slug);
  return json({ ok: true, slug: d.slug });
}
