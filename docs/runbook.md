# Runbook

Run the commands from `backend/`. Replace `sandbox` with `production` as needed.

## First deploy

1. `bunx wrangler login`
2. Create the storage, and put the printed `database_id` in `wrangler.jsonc`:
   ```
   bunx wrangler d1 create comalito-sandbox
   bunx wrangler r2 bucket create comalito-sandbox
   bunx wrangler queues create comalito-sandbox
   bunx wrangler queues create comalito-sandbox-dead
   ```
3. Set the secrets: `openssl rand -hex 32 | bunx wrangler secret put TOKEN_SECRET --env sandbox`. The optional ones are listed at the top of `wrangler.jsonc`.
4. `bun run deploy:sandbox`

`SUPPORT_EMAIL` is a public address shown on `/support` and `/privacy`. The App Store needs a way to reach you there. Cloudflare Email Routing forwards it. The address it forwards to is set in Cloudflare only: don't write it in this repository.

## TestFlight

`make testflight`, from the repository root, archives a release build that uses the sandbox and uploads it. App Store Connect picks the build number. If only the upload failed, `scripts/testflight.sh --upload-only` sends the same archive again.

It needs, once:

1. Your Apple account in Xcode, Settings, Accounts. Xcode then registers the bundle ID with Sign in with Apple and Associated Domains, and makes the certificate and profile. To avoid depending on Xcode staying signed in, the script uses the App Store Connect API key in `~/.appstoreconnect/comal-upload.env` when that file exists. The top of `scripts/testflight.sh` lists what goes in it. The key needs the Admin role. With a lower one Apple refuses the distribution certificate ("Cloud signing permission error"). App Groups are the one thing neither can make: register `group.com.chrisgo.comalito` in the developer portal and assign it to `com.chrisgo.comalito` and `com.chrisgo.comalito.share` by hand, once.
2. An app record in App Store Connect for `com.chrisgo.comalito`. It exists: "Comal", 6852614740. Apple has no API for this step.

Sandbox accounts and public recipes are separate from production and do not move over.

## Deploying and rolling back

`bun run deploy:production` applies migrations first, then the code. Migrations only add, so `bunx wrangler rollback --env production` is always safe on its own.

## Reviewing a report

Alerts carry IDs only. To see what was reported:

```sql
SELECT r.reason, r.created_at, p.recipe_id, p.hidden_at, v.content
FROM reports r JOIN publications p ON p.recipe_id = r.recipe_id
LEFT JOIN recipe_versions v ON v.id = p.live_version_id
WHERE r.resolved_at IS NULL ORDER BY r.created_at;
```

- **It is fine:** resolve the reports, then set `hidden_at = NULL`.
- **It is not:** resolve the reports and set `hidden_at` to the current time in milliseconds.

Three different people reporting a recipe hides it without waiting for you. App Review expects reports to be handled within a day.

After any change by hand, raise the owner's counter and give the row the new number, or phones won't see it:

```sql
UPDATE users SET seq = seq + 1 WHERE id = '<owner>';
UPDATE publications SET hidden_at = NULL, seq = (SELECT seq FROM users WHERE id = user_id) WHERE recipe_id = '<recipe>';
```

## Jobs that keep failing

Messages that fail five times land in the `-dead` queue. Nothing is lost: every ten minutes cron reads unfinished checks and deletions from D1 and queues them again. Fix the cause and wait.

## Restoring D1

A restore replaces the database in place, so it would also bring back deleted accounts, blocks that were undone and recipes made private since.

1. Stop public reads: `bunx wrangler rollback` won't do it, so deploy with the custom domain route removed.
2. Export what must not come back: users with `deleting_at`, `blocks`, and `publications` with state `private`.
3. `bunx wrangler d1 time-travel info comalito`, then `bunx wrangler d1 time-travel restore comalito --timestamp=<time>`. Note the bookmark it prints: that is the way back.
4. Reapply the export.
5. Raise `SYNC_EPOCH` in `wrangler.jsonc`, put the route back, and deploy. Phones then sync from the beginning and send anything the server is missing.

Accounts fully erased before the restore are not in the export. Compare `users` with the bookmark's copy and delete them again.
