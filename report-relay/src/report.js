// Pure logic for turning an in-app channel report into a GitHub issue.
// No network access here, so everything is unit-testable.

export const LABEL = 'channel-report';
const PLATFORMS = new Set(['android-tv', 'android-phone', 'linux', 'other']);
const KINDS = new Set(['manual', 'auto']);
const MAX_ROWS = 20;

/** Thrown for invalid input; `status` is the HTTP status to answer with. */
export class ReportError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

const clip = (v, max) => String(v ?? '').slice(0, max);

/**
 * Validates the JSON body sent by the app. Returns a normalized report.
 * Only the channel id is trusted for lookups; free text is clipped and
 * later escaped before it reaches the issue.
 */
export function parseReport(body) {
  if (!body || typeof body !== 'object') throw new ReportError(400, 'body must be a JSON object');
  const channelId = body.channelId;
  if (typeof channelId !== 'string' || !/^[a-z0-9_]{1,40}$/.test(channelId)) {
    throw new ReportError(400, 'invalid channelId');
  }
  const appVersion = clip(body.appVersion, 20);
  if (!/^\d+\.\d+\.\d+/.test(appVersion)) throw new ReportError(400, 'invalid appVersion');
  const platform = PLATFORMS.has(body.platform) ? body.platform : 'other';
  const kind = KINDS.has(body.kind) ? body.kind : 'manual';
  const sources = Number.isInteger(body.sources) && body.sources >= 0 && body.sources <= 50
    ? body.sources : null;
  return {
    channelId,
    appVersion,
    platform,
    kind,
    sources,
    osVersion: clip(body.osVersion, 40),
    error: clip(body.error, 1500),
  };
}

/** Finds a channel in the app's channels.json document. */
export function findChannel(channelsDoc, id) {
  const list = channelsDoc && Array.isArray(channelsDoc.channels) ? channelsDoc.channels : [];
  return list.find((c) => c && c.id === id) ?? null;
}

export function channelName(channel, id) {
  const n = channel && channel.name;
  if (typeof n === 'string') return n;
  if (n && typeof n === 'object') return n.en || n.he || id;
  return id;
}

/** Makes untrusted text safe inside a markdown table cell. */
export function cell(text) {
  return String(text ?? '')
    .replace(/[\r\n]+/g, ' ')
    .replace(/[|`<>]/g, ' ')
    .replace(/@/g, '@​') // don't ping GitHub users
    .trim() || '—';
}

const marker = (id) => `<!-- tvsrael-channel:${id} -->`;

export function issueMatches(issue, id) {
  return typeof issue?.body === 'string' && issue.body.includes(marker(id)) && !issue.pull_request;
}

const PLATFORM_LABEL = {
  'android-tv': 'Android TV',
  'android-phone': 'Android phone',
  linux: 'Linux desktop',
  other: 'other device',
};

export function reportRow(report, country, now) {
  return `| ${now.toISOString().slice(0, 16).replace('T', ' ')} | ${cell(report.appVersion)} | ` +
    `${PLATFORM_LABEL[report.platform]} ${cell(report.osVersion)} | ${cell(country)} | ` +
    `${report.kind} | ${cell(report.error)} |`;
}

/** Title and body for a new issue, following the repo's bug ticket format. */
export function newIssue(report, name, country, now) {
  const title = `bug: ${name} stream does not play for app users`;
  const body = `${marker(report.channelId)}
Users of the TVsrael app report that **${name}** (\`${report.channelId}\`) does not play. This issue is created and updated automatically from in-app reports; new reports for this channel are added below while it stays open.

Expected Behavior:
Selecting ${name} in the app starts the live stream.

Current Behavior:
The app tried every stream source configured for the channel${report.sources ? ` (${report.sources})` : ''} and none of them played, so users get the "channel unavailable" screen.

Steps to Reproduce:
1. Open TVsrael ${report.appVersion} on ${PLATFORM_LABEL[report.platform]}
2. Select ${name}
3. Wait for the "channel unavailable" screen

Suggested Fix / Context (OPTIONAL):
Find the channel's current stream on the broadcaster's live page and update its \`sources\` in \`assets/channels.json\` on \`main\` (installed apps pick it up without a release). Verify with \`dart run tool/health_check.dart\`. Reports from outside Israel may be geo-blocking rather than a broken source.

### Reports
${summaryLine(1, now)}
<!-- last-comment:${now.toISOString()} -->

${rowsBlock([reportRow(report, country, now)])}
`;
  return { title, body };
}

// GitHub ends a markdown table, and skips markdown on a line, when the line
// starts with an HTML comment. So the hidden markers sit at the end of a
// line or outside the table, with a blank line between them and the table.
const TABLE_HEAD = '| Time (UTC) | App | Device | Country | Kind | Last error |\n' +
  '| --- | --- | --- | --- | --- | --- |';

function rowsBlock(rows) {
  return `<!-- rows-start -->\n\n${TABLE_HEAD}\n${rows.join('\n')}\n\n<!-- rows-end -->`;
}

function summaryLine(count, now) {
  return `**Reports:** ${count} · **Last:** ${now.toISOString().slice(0, 16).replace('T', ' ')} UTC <!-- report-count:${count} -->`;
}

/**
 * Adds a report to an existing issue body. Returns the new body, the new
 * report count, and whether it's time to post a comment (so the maintainer
 * gets a fresh notification at most every `commentEvery` ms).
 */
export function updatedBody(body, report, country, now, commentEvery) {
  const count = Number(/<!-- report-count:(\d+) -->/.exec(body)?.[1] ?? 0) + 1;
  const last = Date.parse(/<!-- last-comment:([^ ]+) -->/.exec(body)?.[1] ?? '');
  const shouldComment = !(now.getTime() - last < commentEvery);

  let next = body.replace(/^.*<!-- report-count:\d+ -->.*$/m, summaryLine(count, now));
  if (shouldComment) {
    next = next.replace(/<!-- last-comment:[^ ]+ -->/, `<!-- last-comment:${now.toISOString()} -->`);
  }
  // Issues opened before the layout fix have the table header above the
  // start marker; drop it, the block below writes its own.
  next = next.replace(`${TABLE_HEAD}\n<!-- rows-start -->`, '<!-- rows-start -->');
  const rows = /<!-- rows-start -->\n([\s\S]*?)<!-- rows-end -->/.exec(next);
  if (rows) {
    const kept = rows[1].split('\n')
      .filter((l) => l.startsWith('|') && !l.startsWith('| Time (UTC)') && !l.startsWith('| ---'))
      .slice(0, MAX_ROWS - 1);
    next = next.replace(rows[0], () => rowsBlock([reportRow(report, country, now), ...kept]));
  }
  return { body: next, count, shouldComment };
}

export function stillBrokenComment(name, count, report, country) {
  return `Still broken: **${count}** report(s) so far for ${name}. Latest from TVsrael ${cell(report.appVersion)} ` +
    `on ${PLATFORM_LABEL[report.platform]} (${cell(country)}): ${cell(report.error)}`;
}
