# TVsrael report relay

A tiny Cloudflare Worker that turns "this channel doesn't play" reports from the app into GitHub issues.

The app can't create issues itself: that needs a GitHub token, and any token shipped inside an APK can be extracted. So the app sends an anonymous report to this Worker, and the Worker, which holds the token as a secret, files the issue.

```text
app ──POST /report──▶ Worker ──GitHub API──▶ issue "bug: Kan 11 stream does not play for app users"
```

## What it does

- **One issue per broken channel.** The first report opens an issue labelled `bug` + `channel-report`, in the repo's bug format. Later reports for the same channel update a counter and a table of the last 20 reports in that issue instead of opening duplicates.
- **Notifications are limited.** Updating an issue body sends no notification. While the issue is open, the Worker adds a "Still broken" comment (which does notify) at most once every 6 hours.
- **When you fix the channel, close the issue.** The next report after that opens a fresh one.
- **Abuse protection.**
  - Only channel ids in the live `channels.json` are accepted, and the issue title uses the name from that file.
  - Free text is clipped and escaped, and `@mentions` are defused.
  - Requests without the app's header are rejected, and each IP is limited to 5 reports a minute.
  - The app also limits itself: automatic reports at most once every 6 hours per channel per device.

## Setup (once, about 10 minutes)

### 1. Create a GitHub token that can only manage issues

1. Go to GitHub → **Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token**.
2. Fill it in:
   - **Name:** `tvsrael-report-relay`
   - **Expiration:** the longest allowed. Note the date: reports stop when it expires, and you'll have to rotate it.
   - **Repository access:** *Only select repositories* → `mikealexx/TVsrael`
   - **Permissions → Repository permissions → Issues:** *Read and write*. Leave everything else at *No access*. *Metadata: read* is added automatically.
3. Generate it and copy the token (`github_pat_...`).

### 2. Create a free Cloudflare account

Sign up at <https://dash.cloudflare.com/sign-up>. The free Workers plan allows 100,000 requests a day, far more than needed. No domain or credit card is required.

### 3. Deploy

```sh
cd report-relay
npx wrangler login                    # opens the browser to authorize
npx wrangler secret put GITHUB_TOKEN  # paste the token from step 1
npx wrangler deploy
```

The deploy prints the Worker's address, for example `https://tvsrael-report.<your-subdomain>.workers.dev`. (The first deploy may ask you to choose a `workers.dev` subdomain.)

### 4. Test it

```sh
curl https://tvsrael-report.<your-subdomain>.workers.dev/
# {"ok":true,"service":"tvsrael-report-relay"}

curl -X POST https://tvsrael-report.<your-subdomain>.workers.dev/report \
  -H 'content-type: application/json' -H 'x-tvsrael-client: 1' \
  -d '{"channelId":"kan11","appVersion":"3.0.0","platform":"other","osVersion":"test","error":"manual test","sources":2,"kind":"manual"}'
# {"ok":true,"issue":12,"duplicate":false}
```

A new issue should appear in the repo. Close it.

### 5. Point the app at it

Add the address, with `/report` at the end, to [`assets/channels.json`](../assets/channels.json):

```jsonc
{
  "schema": 2,
  "minAppVersion": "3.0.0",
  "reportUrl": "https://tvsrael-report.<your-subdomain>.workers.dev/report",
  ...
}
```

Push it to `main`. Installed apps read `channels.json` from `main` on launch, so reporting turns on without a new release. Until `reportUrl` is set, the **Report a problem** button falls back to opening a pre-filled GitHub issue form, and the app never asks about automatic reports.

To test an app build before the URL is on `main`:

```sh
flutter run --dart-define=TVSRAEL_REPORT_URL=https://tvsrael-report.<your-subdomain>.workers.dev/report
```

### 6. Get notified

On the repo page, click **Watch** and choose **All activity**, or *Custom → Issues*. GitHub then emails you, and pushes to the GitHub mobile app if installed, for every new report issue and every "Still broken" comment.

## Maintenance

- **Logs:** `npx wrangler tail` shows requests live. GitHub API errors are logged there.
- **Rotate the token:** create a new one, then run `npx wrangler secret put GITHUB_TOKEN` again. No redeploy is needed.
- **Move or disable reporting:** change or remove `reportUrl` in `channels.json` on `main`.
- **Tests:** `npm test` (Node 18+, no dependencies).

## Request format

`POST /report` with header `X-TVsrael-Client: 1`:

```json
{
  "channelId": "kan11",
  "appVersion": "3.0.0",
  "platform": "android-tv",
  "osVersion": "Android 12 (SDK 31)",
  "error": "PlatformException(VideoError, Source error, ...)",
  "sources": 2,
  "kind": "auto"
}
```

`platform` is one of `android-tv`, `android-phone`, `linux`, `other`. `kind` is `auto` or `manual`. The Worker adds the country from Cloudflare (`request.cf.country`). It never stores or forwards the IP address.

Responses:

| Status | Meaning |
| --- | --- |
| `200` | `{ok, issue, duplicate}` |
| `400` / `404` | Invalid input or unknown channel |
| `403` | Missing client header |
| `429` | Rate limited |
| `502` | GitHub call failed |
