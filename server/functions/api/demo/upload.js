// PUT /api/demo/upload?slug=<slug>&kind=video|poster  (header x-demo-key) body = mp4 bytes (<= 95 MB) or jpeg bytes.
// Writes demos/<slug>/video.mp4 | poster.jpg. After the video lands the record goes live:true.
import { json, authed, denied, validSlug, MAX_VIDEO, MAX_POSTER } from './_lib.js';

export async function onRequestPut({ request, env }) {
  if (!authed(request, env)) return denied();
  const u = new URL(request.url);
  const slug = u.searchParams.get('slug'), kind = u.searchParams.get('kind');
  if (!validSlug(slug) || (kind !== 'video' && kind !== 'poster')) return json({ ok: false, error: 'bad slug or kind' }, 400);
  const rec = await env.DEMOS.get(`demo:${slug}`, 'json');
  if (!rec) return json({ ok: false, error: 'unknown slug' }, 404);
  const len = parseInt(request.headers.get('content-length') || '0', 10);
  const max = kind === 'video' ? MAX_VIDEO : MAX_POSTER;
  if (!len) return json({ ok: false, error: 'content-length required' }, 411);
  if (len > max) return json({ ok: false, error: 'too big' }, 413);
  const video = kind === 'video';
  await env.DEMO_R2.put(`demos/${slug}/${video ? 'video.mp4' : 'poster.jpg'}`, request.body, {
    httpMetadata: { contentType: video ? 'video/mp4' : 'image/jpeg', cacheControl: 'public, max-age=300' },
  });
  if (video) await env.DEMOS.put(`demo:${slug}`, JSON.stringify({ ...rec, live: true }));
  return json({ ok: true, slug, kind, live: video ? true : !!rec.live });
}
