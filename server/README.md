# Demo Better sharing server

This is the optional server that turns a recording into a link. It runs on Cloudflare, which has a free tier for small use. Demo Better works fine as a plain recorder without it.

You'll need:

- A Cloudflare account (cloudflare.com).
- Node.js on your Mac, from nodejs.org. It gives you the `npx` command used below.
- The `server` folder of this project open in Terminal. If you're in the `demo-better` folder, type `cd server`.

Cloudflare may ask for a payment method before it lets you turn on R2, its file storage. Check Cloudflare's current pricing page for what the free allowance covers.

## Set it up

1. Sign in. A browser opens; approve the request.

   ```
   npx wrangler login
   ```

2. Make the place where links are stored. The command prints an `id`. Copy it into `wrangler.toml`, replacing `REPLACE-WITH-YOUR-KV-NAMESPACE-ID`.

   ```
   npx wrangler kv namespace create DEMOS
   ```

3. Make the place where videos are stored.

   ```
   npx wrangler r2 bucket create demo-better-videos
   ```

4. Make the videos readable by the people you send links to. In the Cloudflare dashboard, open R2 object storage, pick the bucket, then Settings.
   - For a real setup, use Custom Domains under Settings. You need a domain that's on Cloudflare, for example `media.yourname.com`.
   - For a quick try, turn on the Public Development URL (r2.dev). Cloudflare rate-limits it and says it's for development only.

   Copy the public address into `wrangler.toml` as `MEDIA_URL`, replacing `https://REPLACE-WITH-YOUR-MEDIA-ADDRESS`. Leave off any slash at the end.

5. Make the website and put it online. The first command asks for a project name (use `demo-better-share` to match `wrangler.toml`) and a production branch (type `main`).

   ```
   npx wrangler pages project create
   npx wrangler pages deploy public
   ```

   When it finishes, it prints the address of your site, something like `https://demo-better-share.pages.dev`.

6. Make a secret key and give it to the server. Make one by running `openssl rand -hex 24` and copy what it prints. Then run the second command and paste the key when it asks.

   ```
   openssl rand -hex 24
   npx wrangler pages secret put DEMO_KEY
   ```

   Then put the site online once more, so it picks up the key:

   ```
   npx wrangler pages deploy public
   ```

7. Put the address from step 5 and the key from step 6 into the two files described in the main README (`demo-server` and `demo-key`).

Keep the key to yourself. Anyone who has it can add and delete videos on your server.

## Settings

All of these go in the `[vars]` section of `wrangler.toml`, and each is optional except `MEDIA_URL`. After a change here, or after adding a secret, run `npx wrangler pages deploy public` again.

| Setting | What it does |
| --- | --- |
| `MEDIA_URL` | Required. The public address of your video bucket. |
| `SITE_URL` | The address of your site. If you leave it out, links use the address the request came to. |
| `OWNER_NAME` | Your name. Titles read "A video for Sam from Alex". |
| `BRAND_NAME` | Small text at the top of the video page. |
| `CTA_URL`, `CTA_TEXT` | Adds a button under the video, such as "Book a call". |
| `ALERT_TO`, `ALERT_FROM` | Email an alert the first time someone watches each video each day. Also needs a `RESEND_API_KEY` secret from resend.com, set with `npx wrangler pages secret put RESEND_API_KEY`. |

## Good to know

- Videos over 95 MB are refused. Demo Better uploads a smaller copy than the one on your Mac, so a few minutes of recording fits.
- Anyone who has a link can watch the video. The page is hidden from search engines, but treat a link like an unlisted video.
- When someone watches for more than three seconds, the server saves a random viewer ID and how long they watched. It doesn't save names, addresses or anything about their browser.
- Taking a link down in the app deletes the video and the page.

## What's in this folder

- `functions/v/[slug].js` is the page people open.
- `functions/api/demo/` holds the pieces the app talks to: make a link, upload, list, delete, and count a view.
- `public/index.html` is a placeholder home page.
- `wrangler.toml` holds the settings above.
