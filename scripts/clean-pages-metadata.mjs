// The Cloudflare Vite plugin writes `.wrangler/deploy/config.json` pointing at
// `dist/wrangler.json`. The Pages workflow deletes `dist/wrangler.json`, which
// leaves the redirect dangling and makes `wrangler pages deploy` fail before it
// uploads anything. Remove both after a GitHub Actions build so the static
// directory has no stale deploy metadata. Local builds keep the files for
// `wrangler deploy` and `wrangler dev`.
import {rm} from 'node:fs/promises';

if (process.env.GITHUB_ACTIONS === 'true') {
  await rm('.wrangler/deploy', {recursive: true, force: true});
  await rm('dist/wrangler.json', {force: true});
  await rm('dist/.assetsignore', {force: true});
}
