// TVsrael report relay — a Cloudflare Worker.
//
// The app POSTs a small anonymous report when a channel won't play. This
// Worker holds the GitHub token (as a secret, never shipped in the app) and
// opens one issue per broken channel, adding later reports to that issue.
//
// POST /report   {channelId, appVersion, platform, osVersion, error, sources, kind}
// GET  /         health check

import {
  LABEL,
  ReportError,
  channelName,
  findChannel,
  issueMatches,
  newIssue,
  parseReport,
  stillBrokenComment,
  updatedBody,
} from './report.js';

const COMMENT_EVERY_MS = 6 * 60 * 60 * 1000; // re-notify at most every 6h
const MAX_BODY_BYTES = 4096;

export default {
  async fetch(request, env, ctx) {
    return handle(request, env, { fetch: globalThis.fetch.bind(globalThis), now: () => new Date() });
  },
};

/** Exported for tests: `deps.fetch` and `deps.now` can be faked. */
export async function handle(request, env, deps) {
  const url = new URL(request.url);
  if (request.method === 'GET' && url.pathname === '/') {
    return json(200, { ok: true, service: 'tvsrael-report-relay' });
  }
  if (url.pathname !== '/report') return json(404, { error: 'not found' });
  if (request.method !== 'POST') return json(405, { error: 'use POST' });

  try {
    if (request.headers.get('x-tvsrael-client') !== '1') {
      throw new ReportError(403, 'unknown client');
    }
    const ip = request.headers.get('cf-connecting-ip') ?? 'unknown';
    if (env.REPORT_LIMITER) {
      const { success } = await env.REPORT_LIMITER.limit({ key: ip });
      if (!success) throw new ReportError(429, 'too many reports, try later');
    }

    const raw = await request.text();
    if (raw.length > MAX_BODY_BYTES) throw new ReportError(413, 'report too large');
    let body;
    try {
      body = JSON.parse(raw);
    } catch {
      throw new ReportError(400, 'invalid JSON');
    }
    const report = parseReport(body);

    // Only channels that exist in the app's list can be reported, and the
    // issue title uses the name from that list, not text from the client.
    const channels = await loadChannels(env, deps);
    const channel = channels ? findChannel(channels, report.channelId) : null;
    if (channels && !channel) throw new ReportError(404, 'unknown channel');
    const name = channelName(channel, report.channelId);

    const country = request.cf?.country ?? request.headers.get('cf-ipcountry') ?? '?';
    const result = await fileReport(env, deps, report, name, country);
    return json(200, { ok: true, ...result });
  } catch (e) {
    if (e instanceof ReportError) return json(e.status, { error: e.message });
    console.error(e);
    return json(502, { error: 'could not reach GitHub' });
  }
}

async function loadChannels(env, deps) {
  try {
    const res = await deps.fetch(env.CHANNELS_URL, { cf: { cacheTtl: 600 } });
    if (!res.ok) return null; // fail open: the id regex still applies
    return await res.json();
  } catch {
    return null;
  }
}

async function fileReport(env, deps, report, name, country) {
  const gh = github(env, deps);
  const now = deps.now();

  const open = await gh('GET', `/issues?state=open&labels=${LABEL}&per_page=100`);
  const existing = open.find((i) => issueMatches(i, report.channelId));

  if (!existing) {
    await gh('POST', '/labels', { name: LABEL, color: 'd73a4a', description: 'Reported from the app' })
      .catch(() => {}); // 422 if it already exists
    const { title, body } = newIssue(report, name, country, now);
    const issue = await gh('POST', '/issues', { title, body, labels: ['bug', LABEL] });
    return { issue: issue.number, duplicate: false };
  }

  const update = updatedBody(existing.body, report, country, now, COMMENT_EVERY_MS);
  await gh('PATCH', `/issues/${existing.number}`, { body: update.body });
  if (update.shouldComment) {
    await gh('POST', `/issues/${existing.number}/comments`, {
      body: stillBrokenComment(name, update.count, report, country),
    });
  }
  return { issue: existing.number, duplicate: true, reports: update.count };
}

function github(env, deps) {
  return async (method, path, payload) => {
    const res = await deps.fetch(`https://api.github.com/repos/${env.GITHUB_REPO}${path}`, {
      method,
      headers: {
        authorization: `Bearer ${env.GITHUB_TOKEN}`,
        accept: 'application/vnd.github+json',
        'x-github-api-version': '2022-11-28',
        'user-agent': 'tvsrael-report-relay',
        ...(payload ? { 'content-type': 'application/json' } : {}),
      },
      body: payload ? JSON.stringify(payload) : undefined,
    });
    if (!res.ok) throw new Error(`GitHub ${method} ${path}: ${res.status} ${await res.text()}`);
    return res.status === 204 ? null : res.json();
  };
}

function json(status, data) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'content-type': 'application/json' },
  });
}
