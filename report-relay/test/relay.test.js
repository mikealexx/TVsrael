import { test } from 'node:test';
import assert from 'node:assert/strict';

import { handle } from '../src/index.js';
import { cell, newIssue, parseReport, updatedBody } from '../src/report.js';

const env = {
  GITHUB_REPO: 'owner/repo',
  GITHUB_TOKEN: 'secret',
  CHANNELS_URL: 'https://example.com/channels.json',
};
const channels = { channels: [{ id: 'kan11', name: { he: 'כאן 11', en: 'Kan 11' } }] };
const now = new Date('2026-12-07T10:00:00Z');
const report = {
  channelId: 'kan11', appVersion: '3.0.0', platform: 'android-tv',
  osVersion: 'Android 12', error: 'Source error', sources: 2, kind: 'auto',
};

/** Fake GitHub + channels host. Records every call. */
function fakeFetch({ issues = [], channelsStatus = 200 } = {}) {
  const calls = [];
  const fn = async (url, init = {}) => {
    const method = init.method ?? 'GET';
    calls.push({ url, method, body: init.body ? JSON.parse(init.body) : undefined, headers: init.headers });
    if (url === env.CHANNELS_URL) {
      return new Response(JSON.stringify(channels), { status: channelsStatus });
    }
    const path = url.replace('https://api.github.com/repos/owner/repo', '');
    if (method === 'GET' && path.startsWith('/issues?')) return Response.json(issues);
    if (method === 'POST' && path === '/labels') return new Response('exists', { status: 422 });
    if (method === 'POST' && path === '/issues') return Response.json({ number: 42 }, { status: 201 });
    if (method === 'PATCH') return Response.json({});
    if (method === 'POST' && path.endsWith('/comments')) return Response.json({}, { status: 201 });
    return new Response('unexpected', { status: 500 });
  };
  fn.calls = calls;
  return fn;
}

function post(body, headers = { 'x-tvsrael-client': '1' }) {
  return new Request('https://relay.example/report', {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...headers },
    body: typeof body === 'string' ? body : JSON.stringify(body),
  });
}

const run = (req, fetch) => handle(req, env, { fetch, now: () => now });

test('creates an issue in the bug format for a new broken channel', async () => {
  const fetch = fakeFetch();
  const res = await run(post(report), fetch);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true, issue: 42, duplicate: false });

  const created = fetch.calls.find((c) => c.method === 'POST' && c.url.endsWith('/issues'));
  assert.equal(created.body.title, 'bug: Kan 11 stream does not play for app users');
  assert.deepEqual(created.body.labels, ['bug', 'channel-report']);
  for (const section of ['Expected Behavior:', 'Current Behavior:', 'Steps to Reproduce:', 'Suggested Fix / Context (OPTIONAL):']) {
    assert.ok(created.body.body.includes(section), section);
  }
  assert.ok(created.body.body.includes('<!-- tvsrael-channel:kan11 -->'));
  assert.ok(!/claude/i.test(created.body.body), 'no attribution footer');
  assert.equal(created.headers.authorization, 'Bearer secret');
});

test('adds to the open issue instead of opening a duplicate', async () => {
  const { body } = newIssue(parseReport(report), 'Kan 11', 'IL', new Date('2026-12-07T09:00:00Z'));
  const fetch = fakeFetch({ issues: [{ number: 7, body }] });
  const res = await run(post(report), fetch);
  assert.deepEqual(await res.json(), { ok: true, issue: 7, duplicate: true, reports: 2 });

  const patch = fetch.calls.find((c) => c.method === 'PATCH');
  assert.ok(patch.url.endsWith('/issues/7'));
  assert.ok(patch.body.body.includes('**Reports:** 2'));
  // Last comment was 1h ago: update silently, no new notification.
  assert.ok(!fetch.calls.some((c) => c.url.endsWith('/comments')));
  assert.ok(!fetch.calls.some((c) => c.method === 'POST' && c.url.endsWith('/issues')));
});

test('comments again once the quiet period has passed', async () => {
  const { body } = newIssue(parseReport(report), 'Kan 11', 'IL', new Date('2026-12-07T01:00:00Z'));
  const fetch = fakeFetch({ issues: [{ number: 7, body }] });
  await run(post(report), fetch);
  const comment = fetch.calls.find((c) => c.url.endsWith('/issues/7/comments'));
  assert.ok(comment.body.body.startsWith('Still broken: **2** report(s)'));
});

test('ignores issues for other channels and pull requests', async () => {
  const other = newIssue(parseReport({ ...report, channelId: 'now14' }), 'Now 14', 'IL', now).body;
  const mine = newIssue(parseReport(report), 'Kan 11', 'IL', now).body;
  const fetch = fakeFetch({ issues: [{ number: 1, body: other }, { number: 2, body: mine, pull_request: {} }] });
  const res = await run(post(report), fetch);
  assert.equal((await res.json()).issue, 42);
});

test('rejects unknown channels, bad input and foreign clients', async () => {
  const fetch = fakeFetch();
  assert.equal((await run(post({ ...report, channelId: 'nope' }), fetch)).status, 404);
  assert.equal((await run(post({ ...report, channelId: '../x' }), fetch)).status, 400);
  assert.equal((await run(post({ ...report, appVersion: 'x' }), fetch)).status, 400);
  assert.equal((await run(post('{not json'), fetch)).status, 400);
  assert.equal((await run(post('x'.repeat(5000)), fetch)).status, 413);
  assert.equal((await run(post(report, {}), fetch)).status, 403);
  assert.ok(!fetch.calls.some((c) => c.url.includes('api.github.com')));
});

test('still files the report when the channel list cannot be loaded', async () => {
  const fetch = fakeFetch({ channelsStatus: 503 });
  const res = await run(post(report), fetch);
  assert.equal(res.status, 200);
  const created = fetch.calls.find((c) => c.method === 'POST' && c.url.endsWith('/issues'));
  assert.ok(created.body.title.includes('kan11'));
});

test('applies the rate limiter', async () => {
  const limited = { ...env, REPORT_LIMITER: { limit: async () => ({ success: false }) } };
  const res = await handle(post(report), limited, { fetch: fakeFetch(), now: () => now });
  assert.equal(res.status, 429);
});

test('answers 502 when GitHub fails', async () => {
  const fetch = async (url) => url === env.CHANNELS_URL
    ? Response.json(channels) : new Response('bad credentials', { status: 401 });
  const res = await run(post(report), fetch);
  assert.equal(res.status, 502);
});

test('health check and routing', async () => {
  const fetch = fakeFetch();
  assert.equal((await run(new Request('https://relay.example/'), fetch)).status, 200);
  assert.equal((await run(new Request('https://relay.example/report'), fetch)).status, 405);
  assert.equal((await run(new Request('https://relay.example/x'), fetch)).status, 404);
});

test('untrusted text cannot break the table or ping users', () => {
  assert.equal(cell('a|b\n<script>`x` @mike'), 'a b  script  x  @​mike');
  assert.equal(cell(''), '—');
});

test('keeps only the most recent rows', () => {
  let { body } = newIssue(parseReport(report), 'Kan 11', 'IL', now);
  for (let i = 0; i < 30; i++) {
    body = updatedBody(body, parseReport(report), 'IL', now, 0).body;
  }
  const rows = /<!-- rows-start -->\n([\s\S]*?)<!-- rows-end -->/.exec(body)[1].trim().split('\n')
    .filter((l) => l.startsWith('| 20'));
  assert.equal(rows.length, 20);
  assert.equal(body.split('| Time (UTC)').length, 2, 'one table header');
  assert.ok(body.includes('**Reports:** 31'));
});

// GitHub stops a table, and renders a line as raw text, when the line starts
// with an HTML comment.
function assertRendersAsTable(body) {
  const lines = body.split('\n');
  const head = lines.findIndex((l) => l.startsWith('| Time (UTC)'));
  assert.ok(head > 0, 'has a table header');
  assert.equal(lines[head - 1], '', 'blank line before the table');
  let i = head + 1;
  assert.ok(lines[i].startsWith('| ---'));
  while (lines[i + 1]?.startsWith('|')) i++;
  assert.ok(i > head + 1, 'rows follow the separator directly');
  assert.equal(lines[i + 1], '', 'blank line after the table');
  const summary = lines.find((l) => l.includes('<!-- report-count:'));
  assert.ok(summary.startsWith('**Reports:**'), 'summary line starts with markdown');
}

test('new and updated issues render the reports as a table', () => {
  let { body } = newIssue(parseReport(report), 'Kan 11', 'IL', now);
  assertRendersAsTable(body);
  body = updatedBody(body, parseReport(report), 'IL', now, 0).body;
  assertRendersAsTable(body);
});

test('updating an issue in the old layout fixes its table', () => {
  const old = `<!-- tvsrael-channel:kan11 -->
### Reports
<!-- report-count:2 -->**Reports:** 2 · **Last:** 2026-12-16 15:22 UTC
<!-- last-comment:2026-12-10T11:17:00.000Z -->

| Time (UTC) | App | Device | Country | Kind | Last error |
| --- | --- | --- | --- | --- | --- |
<!-- rows-start -->
| 2026-12-16 15:22 | 3.0.0 | Android TV 12 | IL | auto | e1 |
| 2026-12-10 11:17 | 3.0.0 | Android TV 12 | IL | auto | e2 |
<!-- rows-end -->
`;
  const { body, count } = updatedBody(old, parseReport(report), 'IL', now, 0);
  assert.equal(count, 3);
  assertRendersAsTable(body);
  assert.equal(body.split('| Time (UTC)').length, 2, 'one table header');
  assert.ok(body.includes('| e1 |') && body.includes('| e2 |'));
  assert.equal((body.match(/report-count:/g) || []).length, 1);
});

test('keeps long multi-source errors, clipped to 1500 characters', () => {
  assert.equal(parseReport({ ...report, error: 'x'.repeat(2000) }).error.length, 1500);
});
