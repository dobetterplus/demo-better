// DELETE /api/demo/<slug>  (header x-demo-key) -> removes the R2 video + poster and the KV record = the link is down.
import { json, authed, denied, validSlug, removeDemo } from './_lib.js';

export async function onRequestDelete({ request, env, params }) {
  if (!authed(request, env)) return denied();
  const slug = String(params.slug || '');
  if (!validSlug(slug)) return json({ ok: false, error: 'bad slug' }, 400);
  await removeDemo(env, slug);
  return json({ ok: true, slug });
}
