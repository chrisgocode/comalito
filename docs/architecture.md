# Architecture

Comal is a native iPhone app that owns the user's recipes, plus a small Cloudflare backend for sync and sharing. Evidence for the choices is in [research.md](research.md).

People who eat together can share a week, a grocery list and a cookbook: [household](household.md).

## Principles

1. **The phone is the source of truth.** Everything except what other people share works offline and signed out, once the speech model for your language has downloaded.
2. **Nothing the user made is ever lost.** Save locally first, keep every version, and make every request safe to repeat.
3. **The model proposes, code checks, the user decides.** A generated recipe is a draft until it is reviewed.
4. **Private by default.** Recordings, stars and meal notes are never shown to anybody. Publishing a recipe and showing a meal to followers are deliberate acts, one at a time.

## Overview

```
iPhone (iOS 26+, SwiftUI, Swift 6)
 ├─ SwiftData store ── recipes, versions, meals, voice memos, outbox
 ├─ Files ──────────── photos, audio
 ├─ Voice pipeline ─── SpeechAnalyzer → corrections → our server or Foundation Models → checks
 └─ Sync engine ────── push outbox, pull changes, background photo uploads
        │ HTTPS, bearer token
Cloudflare Worker (Hono, TypeScript)
 ├─ D1 ────── accounts, recipes, versions, meals, follows, reports
 ├─ R2 ────── photos (private bucket, served through the Worker)
 ├─ Queue ─── moderation, photo and account cleanup (dead-letter queue)
 ├─ Cron ──── re-queue stuck jobs
 └─ Workers AI ── moderation, and writing recipes from transcripts, for people who agreed
```

## iPhone app

- `ComalitoKit` is a Swift package with everything except UI: recipe logic, the voice pipeline, the SwiftData store, sync and the API client. It runs on macOS too, so `swift test` covers it without a simulator, including the real speech and language models. The app target holds SwiftUI, recording, camera and alarms.
- No third-party dependencies.
- Views read SwiftData with `@Query`. All writes go through one main-actor store, which saves the change and its outbox entry in the same transaction. A personal library is a few hundred small records, so a second background context would add risk without a visible gain.

### Voice pipeline

The memo is a saved job, `recorded → transcribed → drafted → reviewed`, so it resumes after a crash or force quit.

1. Record to an `.m4a` on disk, or import one from Files or the share sheet.
2. Transcribe on the phone with `SpeechTranscriber`, or `DictationTranscriber` where that is unavailable. Keep word timings.
3. Apply rules: fix mis-heard units ("£2" → "2 pounds") and resolve self-corrections ("four, no wait, five").
4. If the person is signed in and agreed, our server writes the recipe from the transcript (see "Server drafting"). A lost connection is tried once more; after any failure the phone does it.
   On the phone, ask Foundation Models for the steps, as plain lines, in parts of about 300 words that end at a sentence. Then ask for the foods in every five steps.
   - Plain lines, not `@Generable`: filling in a structure made the model copy whole sentences, skip most of a recording and invent amounts, and it took twice as long.
   - The instructions are in the language of the recording. English ones put English into Spanish recipes.
   - If most of a part is missing from its steps, it is halved and tried again.
   - Apple's safety filter sometimes refuses ordinary kitchen talk, such as "take off their tails, rinse them and put them in". The permissive guardrails only apply to plain text answers, which is another reason for plain lines.
   - A part that is refused or doesn't finish is halved, down to one sentence. That sentence is kept as a step exactly as it was said.
5. Check it against the transcript (`DraftChecker`), whoever wrote it. Amounts, times and servings are read from the words, not from the model. Remove anything that was never said, also "for 8 minutes over medium heat" inside a step, and pots, tools and the stove among the foods. Common foods that the model forgot are added from the steps (`CommonFoods`), and a sentence about a food that is nowhere in the recipe becomes a note. Flag amounts that came from a self-correction.
6. Settle the dish's name (`DishName`), in this order:
   - What was said. A title counts only if it opens the recording or follows words such as "this is" or "así queda". Being in the transcript isn't enough: the model also picks up side dishes and misheard words. If the first title doesn't count, the model is asked once per part what the speaker calls the dish, and the same rule applies to its answer.
   - What an imported recording was called, unless a phone made it up: "New Recording 12", a date, an address. It waits in the memo's draft until the recipe is written. If it shares no word with the recipe, it is marked to check.
   - A suggestion that the model makes from the checked ingredients only, never from the transcript. Always marked to check.
   - While the recipe is being written, a name is shown only if it is certain.
   - A misheard name still counts as said, because it is only compared with the transcript.
7. The user reviews the draft. A flagged line can play the moment in the recording it came from.

If the server isn't used and Foundation Models can't be, the app says why: this iPhone doesn't have them, they are switched off, still downloading, or couldn't write this recording. The middle two continue by themselves once that changes. In every case it offers to send the **transcript** to our server, after asking permission. If that is declined or fails, it opens the editor with the transcript alongside. Audio is never sent to our servers.

**In the background.** `MemoPipeline` belongs to no screen, so people can leave as soon as they stop talking.

- `RecipeWork` asks for a `BGContinuedProcessingTask` when someone starts a recipe. The system shows its progress and lets people stop it. If the system refuses, the app still has the half minute every app gets.
- When the time runs out, the recording is paused at its last saved stage and continues when the app opens.
- Foundation Models limits apps in the background. That error means "later", so it is tried again after 3, 10 and 25 seconds, and then paused. Everything else is told apart as described above, and logged under the category `RecipeWriter`.
- `Notices` sends a local notification when a recipe is ready, needs the person, or was paused. No server or push is involved.
- The speech languages download at first launch, so the first recording doesn't have to wait for them.
- The simulator has no continued background tasks. Check changes here on an iPhone.

### Recipes from pages, photos and videos

These take the same road as a recording. A `Transcript` marked as written goes to the same writer, checks and review.

- **The phone opens the page**, in a hidden web view, never our server. Sites block servers, and we would be copying pages on people's behalf.
- schema.org data in the page becomes the recipe as it is, without a model. Otherwise the text comes from a video's caption and subtitles.
- **A caption often only says where the recipe is.** `PageLoader.follow` opens the address it names, or searches that site for the dish, for at most 40 seconds. It takes a page only if it is about the same dish and has a recipe or amounts, because old and short links end anywhere.
- If that finds nothing and the caption has no amounts, `WatchedVideo` downloads the file the page plays, listens to it and reads its screen, then deletes it. Instagram's page for computers and TikTok's page say where that file is. YouTube has subtitles instead.
- **Order for a link:** the recipe on the page, in its caption or in the cook's own comment; then the site or bio it names; then what its video says and shows in writing; only then its pictures. A page that is only for people who pay isn't read: the recipe links to it.
- **Pictures are the last resort.** Up to 32 stills go to `/v1/draft/look`, where the same model works a recipe out from them. This needs its own consent, since people agreed to sending words. The stills stay in the memo's folder until the recipe is saved. 32 is the most the model takes; a request costs about a tenth of a cent. It names foods well and guesses amounts, so the draft says it is an estimate.
- YouTube's stills are the small previews its player shows along the timeline, since its videos aren't downloaded. They are coarse: starch and flour look alike.
- **A written list is trusted, speech is not.** `DraftChecker` reads spoken amounts again from the words around the food. From written text it keeps what the model copied, as long as the numbers and words are really there.
- **YouTube gives subtitles to its own player only.** The hidden page's player is asked to turn them on, without playing, and we keep what it receives. We never download YouTube's videos: App Store guideline 5.2.3 names them.
- Photos and the words a video shows are read with Vision, and a video's speech like any recording.
- **A share extension** hands things over through an App Group folder (`Inbox`). It does no work itself: extensions get little memory and time. Apps share the same link as an address, text, bytes or "plain text", so `SharedThing` reads every form. The app picks things up when it opens.
- **A recipe with a `link` can't be published** (decided December 2026). It belongs to whoever wrote the page. The app doesn't offer it, and the server refuses it. The link itself can be shared.

### One line for one thing to buy

"1 egg yolk" and "1 large egg" are "2 eggs". `GroceryLine.lines` puts the list together, from entries that stay as the recipes wrote them.

- **Rules, not a model.** `FoodTable` says what about 130 common foods are called in English and Spanish, what comes out of one (a yolk, juice, zest), and what a piece or a cup weighs. The answer is the same on every phone, offline, and at once: 2 ms for 700 entries on a Mac, 10 ms more the first time.
- **Only whole names match.** An egg noodle is never an egg. Sizes, freshness and cutting words are taken away first, so a food that isn't in the table still finds itself.
- **Merge only if buying one thing serves both recipes.** Butter joins unsalted butter and the line says unsalted. Unsalted and salted stay two lines. A can of tomatoes isn't with the tomatoes, nor a jar of thyme with the bunch.
- **Never too little.** A yolk and a white of one recipe are one egg. Of two recipes they are two. What isn't sold in parts is rounded up.
- In Mexico "limón" is a lime and in Spain a lemon, so it is neither.
- Nothing merged is saved. A better table also helps lists that exist, and two phones with different app versions can't damage each other's list.
- A wrong merge can be undone with "Keep apart", which is saved with the entry.

## Data model

| Record | Notes |
|---|---|
| `recipe` | UUID made on the phone. Current content, current version, and where it was forked from |
| `recipe_version` | Every saved edit, with a UUID, its parent version and an optional note about why. Powers history, restore and conflict recovery |
| `publication` | The one version of a recipe that others can see, and its review state. Public reads use only this |
| `meal` | One time you cooked: date, photo, stars, note, optional recipe and its version. `audience` says who sees it and `caption` is what they read. Stars and note never leave the owner's own devices and rows |
| `meal_post` | What others may see of a meal. Made by the server, without a column for stars or notes |
| `like`, `reply` | On a shared meal or a public recipe |
| `entry` | A grocery or a planned meal: small, private, no history. The server keeps both in one table and doesn't look inside |
| `photo` | One per meal, immutable. A 2,048 px image and a 480 px thumbnail, with location metadata removed on the phone |
| `follow`, `block`, `report` | Social and safety |

A **fork** is a new recipe that you own, copied from the published version of someone's recipe. It keeps credit and a link, survives if the original is deleted, and can show what you changed. Photos are not copied, since they belong to the author. The server checks that the source really is published and not blocked; otherwise the copy is saved without credit.

Every record carries a schema number. An app that is too old to understand a record shows it read-only, and the server rejects its writes, so an old phone can't erase new fields.

## Sync

**Push**
- Each change has an ID made on the phone. Inserting that ID is the first statement of the D1 batch, so a replay aborts the whole batch and is reported as already applied.
- Each recipe change names the version it was based on. If that is still current, the change becomes current. If not, the server keeps its current version, stores the incoming one in history, and the app shows a notice. A tablet that was offline for weeks can't overwrite newer work.
- Publishing and unpublishing are separate online commands, never synced fields.
- A change the server permanently rejects is parked with a visible "Not synced" notice. The rest of the queue carries on.
- Meals, groceries and plans have no version history. The most recent edit time wins.

**Pull**
- Every changed row takes its own number from a per-user counter, in the same batch as the write. This includes changes made by the server, such as a review result.
- The Worker reads all tables in one batch, merges by number, and returns a cursor equal to the last number sent. The phone saves the page and the cursor in one transaction.
- Replies include a `syncEpoch` kept in Worker configuration. If it changes, after a database restore, phones pull from zero and push anything the server is missing.
- An app update that raises the schema number also pulls from zero. The current number is 4, for who sees a meal. A record is only marked with the lowest number that can hold it, so older apps can still edit the rest. Deploy the server before the app.

**A household** has a second stream with its own counter and cursor, for what its people share. The server decides whose list a grocery or a plan goes to, and checks membership in the same batch as every write. See [household](household.md).

**Deletes** win over edits. A deleted recipe can be restored for 30 days, then its content is erased and only the tombstone stays.

**Photos** upload through a background `URLSession`. At launch the app compares unconfirmed photos with running uploads and re-queues the missing ones, because a force quit cancels them and tokens expire. The file stays on the phone until the server confirms it. Stored photos are erased only after 30 days with no meal or publication using them.

## Local store

- Each account has its own store, outbox, cursor and upload session. Signing out closes them; it never deletes unsynced work. Recipes made while signed out move into an account once, after asking.
- Autosave is off. Editors work on plain values, and one store function writes the change and its outbox entry together.
- The SwiftData schema is versioned from the first release. The store is copied before a migration and is never deleted automatically.

## Accounts and access

- Sign in with Apple. The Worker verifies Apple's token and nonce, then issues a 30-minute signed access token and a refresh token, stored as a hash with one row per device. Refresh tokens don't rotate, because a lost reply during rotation could sign the user out. Sign-out deletes the row, and unused ones expire.
- Every private query filters by owner. Sync writes require an active account in the same batch; other writes check it first, and the final deletion pass clears anything that slipped between. Private objects answer 404, not 403.
- Photo access comes from the recipe's publication or from ownership, never from knowing the photo's ID.
- Deleting an account blocks writes at once and hides public recipes. The row lets go of the Apple Account and handle right away, so the same person can start over at once. A job then erases rows and photos, removes the name from fork credits, and revokes the Apple token. It runs again after the last access token has expired.

## Sharing and safety

- Publishing submits one exact version and its photo. A queue job checks the text (a phone, email and link filter, then Llama Guard 3) and both image sizes (yes or no questions to Clef 2, which returns probabilities), then approves or holds **that version**, only if it is still the pending one. Editing a published recipe submits a new version while the approved one stays up.
- If the check is down, the job retries. Nothing goes public unchecked. Cron works from job state in D1, not from queue messages, which expire.
- Display names, bios and profile photos go through the same check.
- Any recipe or profile can be reported, and any user blocked. A block removes follows both ways and hides both people from each other. Reports and held items alert the operator.
- Each public recipe has a web page, so it can be shared with people who don't have the app.

## The home page

Shared meals and public recipes of the people you follow, the people at home and yourself, newest first (decided December 2026).

- **Each meal says who sees it:** `me`, `home` or `followers`. A new one starts with the household, or with only you. A meal from before this has no audience and never appears, because nobody agreed to it.
- **`meal_posts` follows the meal.** It is written in the same batch as `meal.save`, and the stored meal decides, so a change that lost against a newer one changes nothing. It holds a copy of what others see and has no place for stars or notes.
- **At home it shows at once. Followers wait for a check** of the exact words and photo, by the same models as recipes. A change to anything they see hides it from them and starts again; a change to stars or notes doesn't. If the check is down, it waits.
- **Anyone can follow anyone,** so "People who follow me" is treated as public, and the screen says so. Followers are listed in You and can be blocked.
- **One rule for who sees what.** `SEES_MEAL` and `SEES_RECIPE` in `lib/posts.ts` are part of every read, like and reply, and of photo requests. A household counts only while both people are in it.
- **Likes and replies made while a meal is only for home stay there.** They carry the household's ID, so opening the meal to followers later doesn't show them what was said at the table.
- **Replies outside home are checked before they are saved,** so the writer knows at once. At home they aren't. If the check is down, nothing is saved and the app says to try again.
- **Names:** people at home are called what they are called there, everyone else by their public name. A public name and handle are asked for once, before the first thing outside home.
- A recipe appears when it is first published. Publishing changes doesn't move it up again.
- The page is read from the primary, so blocks and taking something back work immediately. It asks for 20 at a time, by time and ID. The phone keeps the last page for offline.
- Three different people reporting a meal or a reply hides it until somebody has looked.
- `/v1/feed` stays until no build before the home page is in use.
## Server drafting

**The server writes first, the phone is the backup** (decided December 2026). Phones on older systems have a noticeably weaker model: it missed ingredients and copied sentences instead of writing steps. On a long, messy Spanish recording, Gemma found every ingredient and wrote ten clear steps in about 17 seconds, for well under a tenth of a cent.

- Only when signed in, and only after the person agreed: on the first screen, in Settings, or with "Write it again" on a draft. Signing in for something else, such as publishing, is not agreement.
- The choice is `sendsWords`, kept on the phone. "Not now" leaves everything working, written by the phone.
- Only the transcript is sent, and it isn't stored or logged.
- Transcripts are capped at 40,000 characters. Quota is counted in D1 before the call: 40 a day for each person and 1,000 for everyone. Past that the phone writes.
- Phones without Apple Intelligence have no backup. The recording waits and is tried again when the app opens, or can be written by hand.

Gemma 4 writes the draft. It is given a strict JSON schema, but Workers AI doesn't promise to follow one, so the reply is validated and asked for once more before giving up. Cloudflare's own extraction model, Clairic, does guarantee types, but it copies exact words, so steps would keep every "um" and "no, wait".

## Failure behaviour

| Failure | Result |
|---|---|
| No network, or Worker down | App works; outbox waits and retries with backoff |
| App killed while recording or drafting | Audio is on disk; the job resumes |
| System stops the work in the background | A notification says so; it continues from the last stage when the app opens |
| Our server can't write a recipe | The phone writes it. A phone that can't keeps the words and tries again when the app opens |
| Speech model not downloaded yet | The memo waits as `recorded` and continues once the model arrives |
| Duplicate or replayed request | Applied once |
| D1 overloaded | 503; the phone retries |
| Photo upload fails | Photo stays on the phone and is re-queued |
| Moderation AI down | The new version stays pending; cron re-queues it |
| Bad deploy | Roll back the Worker. Database changes only ever add columns; removals wait a release, so old code keeps working |
| Bad data | Follow the restore runbook below |

**Restoring D1** overwrites the database in place and would undo deletions, blocks and unpublishing. Turn public reads off, export those three, restore, reapply them, raise `syncEpoch`, then reopen. Photos in R2 are not part of a restore.

## What is not backed up by us

Signed-out recipes and all audio exist only on the phone and in its device backup. The app says so. Audio is never sent to our servers.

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
- **A model that plans the week, or sorts and merges the groceries:** word lists and a score of stars and dates do both at once, offline, for free, and never suggest a dish nobody in the house cooks.
- **A feed that is ranked, or shows people you don't follow:** newest first can be read to the end, and then it says so.
- **Notifications for likes and replies, for now:** they need Apple's push service and a key for it.
