// Tests cloudflare/_worker.js without Cloudflare: node test/worker_test.mjs
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const source = await readFile(new URL('../cloudflare/_worker.js', import.meta.url), 'utf8');
const { default: worker } = await import(
  `data:text/javascript;base64,${Buffer.from(source).toString('base64')}`
);

const id = (c) => `UC${c.repeat(22)}`;
const github = 'https://variantthought.github.io';
let store;
let asked;
let youTube;

function reset() {
  store = new Map();
  asked = [];
  youTube = async () => new Response('<feed/>');
  globalThis.caches = {
    default: {
      match: async (key) => store.get(key)?.clone(),
      put: async (key, response) => void store.set(key, response),
    },
  };
  globalThis.fetch = (url) => {
    asked.push(url);
    return youTube(url);
  };
}

async function call(path, init) {
  const jobs = [];
  const response = await worker.fetch(
    new Request(`https://usherplayer.com${path}`, init),
    { ASSETS: { fetch: async () => new Response('page') } },
    { waitUntil: (job) => jobs.push(job) },
  );
  await Promise.all(jobs);
  return response;
}

const tests = {
  async 'asks YouTube for both lists, and nothing else'() {
    const answer = await (await call(`/api/youtube?channels=${id('a')},${id('a')}`)).json();
    assert.deepEqual(answer, { channels: { [id('a')]: { all: '<feed/>', videos: '<feed/>' } } });
    assert.deepEqual(asked, [
      `https://www.youtube.com/feeds/videos.xml?channel_id=${id('a')}`,
      `https://www.youtube.com/feeds/videos.xml?playlist_id=UULF${'a'.repeat(22)}`,
    ]);
  },
  async 'refuses anything that is not 1 to 10 channel IDs'() {
    const eleven = [...'abcdefghijk'].map(id).join(',');
    for (const bad of ['', '?channels=', '?channels=https://example.com', `?channels=${eleven}`]) {
      assert.equal((await call(`/api/youtube${bad}`)).status, 400);
    }
    assert.equal((await call('/api/other')).status, 404);
    assert.equal((await call('/api/youtube', { method: 'POST' })).status, 405);
    assert.equal(asked.length, 0);
  },
  async 'gives every other address to the site'() {
    assert.equal(await (await call('/help/')).text(), 'page');
  },
  async 'keeps a full answer 5 minutes, in any order, for any caller'() {
    await call(`/api/youtube?channels=${id('a')},${id('b')}`);
    const again = await call(`/api/youtube?channels=${id('b')},${id('a')}`, {
      headers: { Origin: github },
    });
    assert.equal(asked.length, 4);
    assert.equal([...store.values()][0].headers.get('cache-control'), 'public, max-age=300');
    assert.equal(again.headers.get('cache-control'), 'no-store');
    assert.equal(again.headers.get('access-control-allow-origin'), github);
  },
  async 'does not keep an answer with a list missing'() {
    youTube = async (url) => new Response('x', { status: url.includes('UULF') ? 500 : 200 });
    const answer = await (await call(`/api/youtube?channels=${id('a')}`)).json();
    assert.deepEqual(answer.channels[id('a')], { all: 'x', videos: null });
    assert.equal(store.size, 0);
  },
  async 'answers when the cache is broken'() {
    globalThis.caches = {
      default: {
        match: async () => { throw new Error('cache'); },
        put: async () => { throw new Error('cache'); },
      },
    };
    assert.equal((await call(`/api/youtube?channels=${id('a')}`)).status, 200);
  },
  async 'does not name other callers'() {
    const response = await call(`/api/youtube?channels=${id('a')}`, {
      headers: { Origin: 'https://example.com' },
    });
    assert.equal(response.headers.has('access-control-allow-origin'), false);
  },
  async 'gives up after 6 seconds when a list stalls half way'() {
    youTube = async () => new Response(new ReadableStream({ start() {} }));
    const start = Date.now();
    const answer = await (await call(`/api/youtube?channels=${id('a')}`)).json();
    assert.deepEqual(answer.channels[id('a')], { all: null, videos: null });
    assert.ok(Date.now() - start < 7000);
  },
};

let failed = 0;
for (const [name, run] of Object.entries(tests)) {
  reset();
  try {
    await run();
    console.log(`ok    ${name}`);
  } catch (error) {
    failed++;
    console.log(`FAIL  ${name}\n      ${error.message}`);
  }
}
console.log(`${Object.keys(tests).length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
