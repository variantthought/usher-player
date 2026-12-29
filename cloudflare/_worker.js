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
          'Vary': 'Origin',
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
          'Vary': 'Origin',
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
          'Vary': 'Origin',
        },
      });
    }

    // Remove duplicates, keep first occurrence order.
    const seen = new Set();
    const ids = channelsParam.split(',').map((s) => s.trim()).filter((s) => s && !seen.has(s) && (seen.add(s), true));

    // 1 to 10 IDs, each matching ^UC[A-Za-z0-9_-]{22}$.
    if (ids.length < 1 || ids.length > 10) {
      return new Response('Need 1 to 10 channel IDs', {
        status: 400,
        headers: {
          'Content-Type': 'text/plain; charset=utf-8',
          'Cache-Control': 'no-store',
          'Vary': 'Origin',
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
            'Vary': 'Origin',
          },
        });
      }
    }

    // CORS: only the GitHub Pages mirror is allowed to call directly.
    const origin = request.headers.get('Origin');
    const allowOrigin = origin === 'https://variantthought.github.io' ? origin : '';

    // Fetch both public YouTube lists per channel, in parallel, 6 s each.
    // One failing list (or channel) never fails the others; overall stays 200.
    const results = await Promise.all(ids.map((id) => fetchChannel(id)));

    const channels = {};
    for (let i = 0; i < ids.length; i++) {
      channels[ids[i]] = results[i];
    }

    // Cloudflare may cache successful answers for 5 minutes (s-maxage); the
    // browser must not store them (max-age=0). Vary on Origin for the CORS header.
    const corsHeaders = {
      'Access-Control-Allow-Origin': allowOrigin,
      'Vary': 'Origin',
      'Cache-Control': 'public, s-maxage=300, max-age=0',
    };

    return new Response(JSON.stringify({ channels }), {
      status: 200,
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        ...corsHeaders,
      },
    });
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

async function fetchYtXml(url) {
  try {
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 6000);
    const res = await fetch(url, { signal: controller.signal });
    clearTimeout(timeout);
    if (!res.ok) return null;
    return await res.text();
  } catch (_) {
    return null;
  }
}
