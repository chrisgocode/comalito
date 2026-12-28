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

## From pull request to TestFlight

1. A pull request starts `.github/workflows/ci.yml`. It checks only the parts that changed: the app, the backend, or the workflow and scripts. A file it doesn't recognise starts every check.
2. The `gate` check passes when every check the change needed has passed. It is the only required one.
3. With auto-merge on, GitHub merges when `gate` passes and the branch is up to date with `main`. Turn it on for each pull request: `gh pr merge <number> --auto --merge`. GitHub doesn't update the branch by itself: if `main` moved on, press **Update branch**, and the checks run again. Squashing or rebasing would make other branches that build on this one conflict.
4. Xcode Cloud sees the change on `main`, archives the app with the sandbox server, and sends it to the Family group in TestFlight. `ci_scripts/` sets the server, and stops the build if the archived app uses any other.

**The backend is still deployed by hand.** An app build can reach TestFlight before the server change it needs. When a pull request changes both, run `bun run deploy:sandbox` from its branch before merging. The server must then keep working for the app people already have.

`[ci skip]` in the title or message of the newest commit stops Xcode Cloud from building it.

### Running a check again

On the pull request, open the failed check, then **Re-run jobs**, **Re-run failed jobs**. Or `gh run rerun <run> --failed`. `gate` runs again with them, and auto-merge stays on.

**The `app` check got no Mac.** GitHub sometimes has none free. The check waits, usually up to 10 minutes. If it gives up, after about 15, the job shows as cancelled with "The job was not acquired by Runner of type hosted even after multiple attempts", and `gate` fails. Nothing is wrong with the change: run it again as above.

**A TestFlight build failed.** App Store Connect, Comal, Xcode Cloud, open the build, **Rebuild**. If `ci_post_xcodebuild.sh` stopped it, the log names the server the app used.

### Setting up Xcode Cloud, once

Do this when `ci_scripts/` is on `main`, and `main` has everything the newest TestFlight build has. Otherwise the first delivery replaces the app on people's phones with an older one, which may not open what the newer one saved.

In Xcode, on an up-to-date `main`:

1. Report navigator, **Cloud**, **Get Started**. Choose **Comalito**, not ComalitoKit, and the team 84GUA7PC77.
2. If Xcode can't match the app: the bundle ID is set in `Config/`, and Xcode Cloud may want it in the project. Type `com.chrisgo.comalito` under the Comalito target, Signing & Capabilities. Do the same with `com.chrisgo.comalito.share` for ComalitoShare if it exists. Finish the setup, then undo it with `git restore Comalito.xcodeproj`. Apple warns that workflows then show only in App Store Connect.
3. **Edit Workflow**:
   - General: name it "TestFlight".
   - Environment: Xcode 27.2, the version in `ci.yml`, not "Latest Release". Change both together.
   - Start Conditions: keep **Branch Changes** with the custom branch `main`. Delete **Pull Request Changes**.
   - In Branch Changes, Files and Folders: **Custom Conditions**, **Start a Build**, **Any File**, one for each folder: `Comalito`, `ComalitoKit`, `ComalitoShare`, `Comalito.xcodeproj`, `Config`, `ci_scripts`. Leave **Auto-cancel Builds** on.
   - Actions: one **Archive**, platform iOS, scheme Comalito. Deployment Preparation **None** for now. Delete any other action: tests run on GitHub, and the 25 hours a month are shared with another app.
4. Grant access to the GitHub repository, then start the first build on `main`. It is build 1, a number TestFlight already has, so it must not be delivered. It proves that the archive and the two scripts work.

Then in App Store Connect, Comal, **Xcode Cloud**:

5. Settings, **Build Number**, **Edit** next to Next Build Number: `100`. It only has to be higher than every build in TestFlight.
6. Manage Workflows, TestFlight. Archive: Deployment Preparation **TestFlight (Internal Testing Only)**. Post-Actions: add **TestFlight Internal Testing**, and under it the group **Family**.
7. Start a build on `main`, and check that it arrives in TestFlight.

### GitHub settings, once

Apply these after `ci.yml` is on `main` and `gate` has reported there. Before that, a required `gate` blocks every open pull request whose branch doesn't have the workflow yet.

Settings, General, Pull Requests: turn on **Allow auto-merge** and **Always suggest updating pull request branches**.

```sh
gh api -X PATCH repos/chrisgocode/comalito -F allow_auto_merge=true -F allow_update_branch=true
```

Settings, Rules, Rulesets, New branch ruleset: name `main`, enforcement Active, empty bypass list, target the default branch. Turn on:

- **Restrict deletions** and **Block force pushes**.
- **Require a pull request before merging**, with 0 approvals: you can't approve your own.
- **Require status checks to pass**: add `gate` from GitHub Actions, and turn on **Require branches to be up to date before merging**.

```sh
gh api -X POST repos/chrisgocode/comalito/rulesets --input - <<'JSON'
{
  "name": "main",
  "target": "branch",
  "enforcement": "active",
  "bypass_actors": [],
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    {
      "type": "pull_request",
      "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": false,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": false
      }
    },
    {
      "type": "required_status_checks",
      "parameters": {
        "strict_required_status_checks_policy": true,
        "required_status_checks": [{ "context": "gate", "integration_id": 15368 }]
      }
    }
  ]
}
JSON
```

15368 is GitHub Actions, so nothing else can report a `gate`.

## TestFlight from a Mac

The backup for when Xcode Cloud is down or out of hours. App Store Connect gives it the next free number, which is the one Xcode Cloud would use next. So after using it, raise Next Build Number in App Store Connect, or the next automatic build is refused.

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

Meals and replies have their own table. To see what was reported:

```sql
SELECT r.kind, r.reason, r.created_at, r.subject_id, m.content, m.photo_id, m.hidden_at, y.text, y.photo_id, y.hidden_at
FROM post_reports r LEFT JOIN meal_posts m ON m.meal_id = r.subject_id LEFT JOIN replies y ON y.id = r.subject_id
WHERE r.resolved_at IS NULL ORDER BY r.created_at;
```

Resolve them with `UPDATE post_reports SET resolved_at = unixepoch() * 1000 WHERE subject_id = '<id>'`, then set `hidden_at` in `meal_posts` or `replies` the same way. For a meal, also give the row in `meals` the new number, so its owner's phone hears about it. A changed meal keeps its `hidden_at`: only you can lift it.

After any change by hand, raise the owner's counter and give the row the new number, or phones won't see it:

```sql
UPDATE users SET seq = seq + 1 WHERE id = '<owner>';
UPDATE publications SET hidden_at = NULL, seq = (SELECT seq FROM users WHERE id = user_id) WHERE recipe_id = '<recipe>';
UPDATE meals SET seq = (SELECT seq FROM users WHERE id = user_id) WHERE id = '<meal>';
```

## Jobs that keep failing

Messages that fail five times land in the `-dead` queue. Nothing is lost: every ten minutes cron reads unfinished checks and deletions from D1 and queues them again. Fix the cause and wait.

## Restoring D1

A restore replaces the database in place, so it would also bring back deleted accounts, blocks that were undone, and recipes and meals made private since.

1. Stop public reads: `bunx wrangler rollback` won't do it, so deploy with the custom domain route removed.
2. Export what must not come back: users with `deleting_at`, `blocks`, `publications` with state `private`, and `meals` whose `audience` is `me` or that are deleted. After restoring, delete the `meal_posts` of those.
3. `bunx wrangler d1 time-travel info comalito`, then `bunx wrangler d1 time-travel restore comalito --timestamp=<time>`. Note the bookmark it prints: that is the way back.
4. Reapply the export.
5. Raise `SYNC_EPOCH` in `wrangler.jsonc`, put the route back, and deploy. Phones then sync from the beginning and send anything the server is missing.

Accounts fully erased before the restore are not in the export. Compare `users` with the bookmark's copy and delete them again.
