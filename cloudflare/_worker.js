// Usher Web v0.23 — Cloudflare Pages advanced-mode worker.
// Runs from the output directory root (web-domain). Only handles GET /api/youtube;
// everything else passes to env.ASSETS.fetch(request).
export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const path = url.pathname;

    // Not an API call: serve the static site.
    if (!path.startsWith('/api/')) {
      return env.ASSETS.fetch(request);
    }

    // Only /api/youtube exists; every other /api/* path is 404.
    if (path !== '/api/youtube') {
      return new Response('Not found', {
        status: 404,
        headers: {
          'Content-Type': 'text/plain; charset=utf-8',
          'Cache-Control': 'no-store',
        },
      });
    }

    // Only GET is allowed.
    if (request.method !== 'GET') {
      return new Response('Method not allowed', {
        status: 405,
        headers: {
          'Content-Type': 'text/plain; charset=utf-8',
          'Cache-Control': 'no-store',
          'Allow': 'GET',
        },
      });
    }

    const channelsParam = url.searchParams.get('channels');
    if (!channelsParam) {
      return new Response('Missing channels', {
        status: 400,
        headers: {
          'Content-Type': 'text/plain; charset=utf-8',
          'Cache-Control': 'no-store',
        },
      });
    }

    // Remove duplicates, keep first occurrence order.
    const seen = new Set();
    const ids = channelsParam
      .split(',')
      .map((s) => s.trim())
      .filter((s) => s && !seen.has(s) && (seen.add(s), true));

    // 1 to 10 IDs, each matching ^UC[A-Za-z0-9_-]{22}$.
    if (ids.length < 1 || ids.length > 10) {
      return new Response('Need 1 to 10 channel IDs', {
        status: 400,
        headers: {
          'Content-Type': 'text/plain; charset=utf-8',
          'Cache-Control': 'no-store',
        },
      });
    }

    const idRe = /^UC[A-Za-z0-9_-]{22}$/;
    for (const id of ids) {
      if (!idRe.test(id)) {
        return new Response('Invalid channel ID', {
          status: 400,
          headers: {
            'Content-Type': 'text/plain; charset=utf-8',
            'Cache-Control': 'no-store',
          },
        });
      }
    }

    // One stored answer per set of channels, whatever their order or the caller.
    const cacheKey = `https://usherplayer.com/api/youtube?channels=${[...ids].sort().join(',')}`;
    let body = null;
    try {
      const stored = await caches.default.match(cacheKey);
      if (stored) body = await stored.text();
    } catch (_) {
      // A cache error never breaks the answer.
    }

    if (body === null) {
      // One failing list or channel never fails the others.
      const results = await Promise.all(ids.map((id) => fetchChannel(id)));
      body = JSON.stringify({
        channels: Object.fromEntries(ids.map((id, i) => [id, results[i]])),
      });
      // Keep it 5 minutes, only when YouTube gave every list.
      if (results.every((r) => r.all !== null && r.videos !== null)) {
        try {
          const stored = new Response(body, {
            headers: {
              'Content-Type': 'application/json; charset=utf-8',
              'Cache-Control': 'public, max-age=300',
            },
          });
          ctx.waitUntil(caches.default.put(cacheKey, stored).catch(() => {}));
        } catch (_) {
          // A cache error never breaks the answer.
        }
      }
    }

    const headers = {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      'Vary': 'Origin',
    };
    // The copy of Usher Web on GitHub Pages uses this address too.
    const origin = request.headers.get('Origin');
    if (origin === 'https://variantthought.github.io') {
      headers['Access-Control-Allow-Origin'] = origin;
    }
    return new Response(body, { status: 200, headers });
  },
};

// Fetches "all" (channel_id) and "videos" (UULF playlist) RSS for one channel.
// Returns { all: xml | null, videos: xml | null }; a failure yields null.
async function fetchChannel(id) {
  const allUrl = `https://www.youtube.com/feeds/videos.xml?channel_id=${encodeURIComponent(id)}`;
  // playlist_id=UULF + channel ID without its leading "UC" → normal videos only.
  const videosUrl = `https://www.youtube.com/feeds/videos.xml?playlist_id=UULF${id.slice(2)}`;
  const [allXml, videosXml] = await Promise.all([
    fetchYtXml(allUrl),
    fetchYtXml(videosUrl),
  ]);
  return { all: allXml, videos: videosXml };
}

// Reads one YouTube list, 6 seconds at most, body included. Null if it fails.
async function fetchYtXml(url) {
  const controller = new AbortController();
  let timer;
  const tooSlow = new Promise((resolve) => {
    timer = setTimeout(() => {
      resolve(null);
      controller.abort();
    }, 6000);
  });
  const read = (async () => {
    try {
      const res = await fetch(url, { signal: controller.signal });
      return res.ok ? await res.text() : null;
    } catch (_) {
      return null;
    }
  })();
  try {
    return await Promise.race([read, tooSlow]);
  } finally {
    clearTimeout(timer);
  }
}
