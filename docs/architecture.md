# Architecture

Comalito is a native iPhone app that owns the user's recipes, plus a small Cloudflare backend for sync and sharing. Evidence for the choices is in [research.md](research.md).

## Principles

1. **The phone is the source of truth.** Everything except the social tab works offline and signed out.
2. **Nothing the user made is ever lost.** Save locally first, keep every version, make every upload safe to repeat.
3. **The model proposes, code checks, the user decides.** A generated recipe is a draft until it is reviewed.
4. **Private by default.** Recording audio and the meal diary never become public. Publishing a recipe is a deliberate act.

## Overview

```
iPhone (iOS 26+, SwiftUI, Swift 6)
 ├─ SwiftData store ── recipes, versions, meals, voice memos, outbox
 ├─ Files ──────────── photos, audio
 ├─ Voice pipeline ─── SpeechAnalyzer → corrections → Foundation Models → checks
 └─ Sync engine ────── push outbox, pull changes, background photo uploads
        │ HTTPS, bearer token
Cloudflare Worker (Hono, TypeScript)
 ├─ D1 ────── accounts, recipes, versions, meals, follows, reports
 ├─ R2 ────── photos (private bucket, served through the Worker)
 ├─ Queue ─── moderation, photo and account cleanup (dead-letter queue)
 ├─ Cron ──── re-queue stuck jobs
 └─ Workers AI ── moderation, and recipe drafting for phones without Apple Intelligence
```

## iPhone app

- `ComalitoKit` is a Swift package with no UI: quantities, scaling, recipe diffs, transcript rules, sync logic and the API client. It is tested on the Mac without a simulator. The app target holds SwiftUI, SwiftData, audio and camera code.
- No third-party dependencies.
- Views read SwiftData with `@Query`. All writes go through one main-actor store, which saves the change and its outbox entry in the same transaction. A personal library is a few hundred small records, so a second background context would add risk without a visible gain.

### Voice pipeline

The memo is a saved job, `recorded → transcribed → drafted → reviewed`, so it resumes after a crash or force quit.

1. Record to an `.m4a` on disk, or import one from Files or the share sheet.
2. Transcribe on the phone with `SpeechTranscriber`, or `DictationTranscriber` where that is unavailable. Keep word timings.
3. Apply rules: fix mis-heard units ("£2" → "2 pounds") and resolve self-corrections ("four, no wait, five").
4. Stream a structured recipe from Foundation Models. Long transcripts are split at sentence boundaries and merged.
5. Check it against the transcript. Remove anything that was never said. Flag amounts that came from a self-correction.
6. The user reviews the draft. A flagged line can play the moment in the recording it came from.

If Foundation Models are unavailable, the app offers to send the **transcript** to our server, after asking permission. If that is declined or fails, it opens the editor with the transcript alongside. Audio never leaves the phone.

## Data model

| Record | Notes |
|---|---|
| `recipe` | ID made on the phone. Current content, version, visibility (`private` or `public`), and where it was forked from |
| `recipe_version` | Every saved edit, with an optional note about why. Powers history, restore and conflict recovery |
| `meal` | One time you cooked: date, photos, rating, notes, optional recipe and its version. Always private |
| `photo` | Immutable. A 2,048 px image and a 480 px thumbnail, with location metadata removed on the phone |
| `follow`, `block`, `report` | Social and safety |

A **fork** is a new recipe that you own, copied from one version of someone's public recipe. It keeps credit and a link, survives if the original is deleted, and can show what you changed. Photos are not copied, since they belong to the author.

## Sync

- **Push.** Each outbox entry has an ID made on the phone. The server ignores IDs it has already applied, so a lost reply is safe to retry.
- **Pull.** Every write takes the next number from a per-user counter in the same D1 batch. The phone asks for everything after the last number it saw.
- **Conflicts.** The last write becomes current and the other stays in version history, with a notice in the app. Merging ingredient lines automatically could produce a recipe nobody wrote.
- **Deletes** are tombstones, so they reach other devices.
- **Photos** upload through a background `URLSession` that continues after the app is suspended. The record syncs first and shows a placeholder elsewhere until the image arrives.

## Accounts and access

- Sign in with Apple. The Worker verifies Apple's token and nonce, then issues a 30-minute signed access token and a long-lived refresh token stored only as a hash. Refresh tokens don't rotate, because a lost reply during rotation would sign the user out.
- Every private query filters by owner. Private objects answer 404, not 403.
- Deleting an account blocks sign-in at once and hides public recipes. A queued job then erases rows and photos.

## Sharing and safety

- Publishing sets a recipe to `pending`. A queue job checks text and photo, then marks it `public` or `held`. If the check is down, the job retries and nothing goes public unchecked.
- The feed is a query over the people you follow, not a copy per follower. Revisit if someone follows thousands of accounts.
- Any recipe or profile can be reported, and any user blocked. A block hides both people from each other.
- Each public recipe has a web page, so it can be shared with people who don't have the app.

## Failure behaviour

| Failure | Result |
|---|---|
| No network, or Worker down | App works; outbox waits and retries with backoff |
| App killed while recording or drafting | Audio is on disk; the job resumes |
| Duplicate or replayed request | Applied once |
| D1 overloaded | 503; the phone retries. Reads for the feed come from replicas |
| R2 or upload failure | Photo stays on the phone and retries |
| Moderation AI down | Recipe stays `pending`; cron re-queues it |
| Bad deploy or bad data | Roll back the Worker; restore D1 to any minute in 30 days |

## Growth path

| Pressure | Next step |
|---|---|
| D1 near 10 GB or its write limit | Move private recipes, versions and meals to one database per user. They are only ever read by owner. The social index stays shared |
| Photo traffic | Cache public photos at the edge |
| Slow feed for heavy followers | Store precomputed feeds for those accounts |

## Decided against

- **CloudKit for private data plus Cloudflare for social:** two sync systems and two sources of truth for one recipe.
- **Whisper on the phone or server:** a 600 MB+ download or audio leaving the phone, for a job Apple's built-in model already does.
- **Durable Objects now:** nothing in v1 is live or collaborative.
- **Likes and comments:** forking is the social act. Comments also add most of the moderation work.
