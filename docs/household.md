# Household

**Status: built, except notifications.** For the people you eat with: one week, one grocery list and one cookbook. The screens as they were drawn first: [starting](design/household/1-start.jpg), [cookbook](design/household/2-cookbook.jpg), [week and groceries](design/household/3-week-and-groceries.jpg), [who sees what](design/household/4-control.jpg).

## In short

1. One household per person, up to 10 people. Everyone can do the same things.
2. The week and the groceries are shared completely. There is no second, private list.
3. Recipes are shared one by one. A shared recipe is in **our cookbook**, where everyone can cook it and change it. Every change has a name on it.
4. A recipe keeps one comal, and everyone's plates pile up on it.
5. Recordings, stars and meal notes are never shared.
6. Nobody loses a recipe when somebody leaves.

## What is shared

| | At home | Why |
|---|---|---|
| This week | All of it, with who cooks | Two plans for one table is no plan |
| Groceries | All of it, with who added and who ticked | The same |
| Recipes | Only those in our cookbook | People keep drafts, surprises and family matters to themselves |
| Meals | Photo, day, cook's name and what they say about it. Each meal has "Who sees this plate", and starts at home. "Show my plates" switches where new ones start | "Beto made it on Friday" is the point of a family cookbook |
| Likes and replies on a meal shown only at home | Everyone at home, and nobody else, also if the meal is opened to followers later | They were said at the table |
| Stars, meal notes | Never | They are honest because nobody at home reads them. Fill the week still uses your own |
| Recordings | Never | Audio never leaves the phone. Changing that needs its own decision |
| Changes from before sharing | Never | The reasons were written for yourself. Sharing starts at the recipe as it is now |

Meals from before joining aren't shown to others. Nobody agreed to that when they added them.

## The people

- Whoever starts it gives it a name ("Casa Marín"). Everyone chooses what they are called at home: "Mamá", not a public handle. The two are never linked on screen.
- **At the table** is a number, for children and guests without a phone. New plans and groceries start from it.
- Anyone can invite, plan, change and tick. Only the person who started it can remove somebody. If they leave, that passes to whoever has been there longest.
- Signing in is required, because it lives on the server. The heading says so: "Sign in to share your kitchen".

## Starting and joining

**Start.** "Share your kitchen", from You or from the Share button on Groceries. What is shared, a name, what they call you, Start.

**Put in our cookbook.** One list of your recipes, all ticked. Untick what is yours alone. A switch, on, does the same for recipes you add later.

**Invite.** A link to send, or a code to scan when the person is in the kitchen.
- One link lets in one person and works for 7 days. Used, expired and cancelled ones all read the same: "Each one is for one person, for 7 days. Ask for a new one". Unused ones can be cancelled, and ten can be open at once.
- Without the app, the link opens a page with the household's name, who invited you, and the App Store.
- The link says "Elena" and "Casa Marín" and nothing else until you are in.

**Join.** Who invites you, what will be shared, what they call you, Join. Who else is in it shows afterwards. Then the same list of recipes. Your groceries and planned meals are added to theirs, which the screen says before you tap. Two dinners on one day both stay, unless they are the same dish.

Already in a household: leave that one first. The screen says so and opens it.

**Coming back after leaving** doubles nothing. Groceries and planned meals that are still on the shared list stay out, and copies of recipes that are in our cookbook start unticked, with "Already in our cookbook".

## Our cookbook

- Recipes gets three filters: **All · Our cookbook · Only mine**. New ones say "New from Beto" until opened.
- **Changes** already have a reason. Now they have a name too: "Was 4. Beto changed it, December 26. Mamá said more".
- **Cooked 19 times** counts everyone. It opens all the plates, with a name under each.
- *Who can see this* becomes **Only me · Our cookbook · Anyone**. A recipe saved from a page can be in our cookbook. It still can't be published.
- Only the person a recipe belongs to can publish it, delete it or take it out. Then the others are offered a copy for 30 days.
- "Make it mine" also works at home, for when Beto wants his own way of doing it. The copy says who it is from.

**Two people change it at once.** The phone puts both sets of changes together, line by line. If they touched different lines, nobody is asked anything. If they changed the same line, the one saved first stands, and the second person is asked once: "Keep 6" or "Use 5". Until they answer, nothing is blocked, and their version is in Changes. The same happens when a change arrives while the editor is open.

## This week

- A dish can say who cooks. In its ••• menu: the names, or nobody yet.
- The first dish of today is on Home for everyone, "Tonight, Mamá cooks", until somebody has cooked it.
- Whoever taps Cooked it gets the plate. The week shows it to everyone: "Cooked by Mamá".
- Fill the week picks from our cookbook and your own recipes, by your own stars. If it picks one that is only yours, it goes in the plan by name, and only you can open it. The menu offers to put it in our cookbook.

## Groceries

- A ticked line says who took it. A new one says who added it.
- **Somebody is shopping:** three ticks within ten minutes put a small flame at the top, "Beto is shopping, 7 left". It goes out ten minutes after the last tick. Nothing uses location and nobody has to press anything.
- An amount that somebody changes while you shop is marked in yellow: "Was 2. Elena changed it". This is the correction mark doing its usual job.
- Both phones offline in the shop: ticks from both are kept. The same thing ticked twice is ticked once.
- The aisle now called Household becomes **Cleaning and paper**, so the word means one thing.

## Leaving

At any time, without asking anybody. The screen says what happens before you tap.

| | You | The others |
|---|---|---|
| Recipes in our cookbook | Keep all of them, as your own copies | Keep all of them |
| Your plates | Go with you | No longer see them |
| Week and groceries | Keep a copy | Keep them |
| Your name on changes | Stays | Stays. After you delete your account it says "Someone who left" |

Being removed is the same, with a notice. The last person to leave closes the household.

Blocking somebody you live with in the app doesn't remove them. The block screen says so and offers to leave.

## Words

Household (the thing), its own name everywhere else. Our cookbook · Only mine · At the table · Who cooks · Invite · Leave. Never group, team, member, admin, role or permission. Never "her" or "his": use the name.

## Server

New tables, all additive.

```sql
households         (id, name, table_size, started_by, seq, created_at, closed_at)
household_members  (household_id, user_id, name, shows_plates, joined_at, left_at, seq)
                   -- UNIQUE (user_id) WHERE left_at IS NULL: one household per person
household_invites  (id, household_id, invited_by, token_hash, created_at, expires_at, used_by, used_at, cancelled_at)
household_recipes  (household_id, recipe_id, removed_at, replaced_by, seq)
household_versions (household_id, version_id, recipe_id, seq)
household_plates   (meal_id, household_id, user_id, recipe_id, photo_id, crop, title, cooked_at, removed_at, seq)
household_copies   -- which copy was made of what, filled and emptied while somebody leaves
ALTER TABLE recipe_versions ADD COLUMN author_id TEXT
ALTER TABLE recipes ADD COLUMN copied_from TEXT
```

- **A second stream.** `households.seq` works exactly like `users.seq`. `GET /v1/household/pull?after=` has its own cursor. A phone first asks which household it is in, so a removed person gets "none" and not an error.
- **Shared groceries and plans** stay in `entries`, with the household's id as the owner. The existing queries and indexes work unchanged. The server decides whose list a change goes to, so an older app's changes land on the shared list too.
- **A recipe stays its owner's row.** An edit by Beto writes a version into Elena's recipe with `author_id` Beto, and takes a number from both counters. Her other devices, even with an older app, see an ordinary new version.
- **`household_versions` lists what the household may see.** Putting a recipe in adds only its current version, so earlier changes can't leak.
- **`household_plates` is a separate table on purpose.** It has no column for stars or notes, so no query can send them by mistake. It is written in the same batch as the meal. Only meals cooked since the person joined are in it.
- **Every write checks membership in its own batch.** The first statement already fails if the account is being deleted. It now also fails if the person isn't in the household. There is no gap between checking and writing.
- **Photos:** a plate's photo can be read by its owner, or through a row in `household_plates` of a household you are in now.
- **Invitations:** 256 random bits, stored hashed, used up in the same batch that adds the person. That batch also checks for 10 people, an existing household and blocks. All refusals read the same, so a link can't be used to find out who blocked whom.

**Leaving** is one batch: access ends and all copies exist, or nothing happened. It was planned as a queue job, but then a phone could see the time between. The recipes of the one who leaves stay as copies that belong to whoever has been there longest, with every version and its author. The one who leaves gets copies of the others' recipes, the week and the groceries. `replaced_by` and `copied_from` tell phones which recipe a copy stands for, so plans and meals still point to the right dish. Deleting an account does the same before erasing anything.

## Phone

- The store adds the household, its people, its plates, and an author on versions. All of it is optional or new, so SwiftData migrates it by itself.
- A recipe that leaves the phone is hidden first and erased at the next start, because a screen may still show it. Photos of others' plates are cached, and erased when the plate goes or somebody leaves.
- `Library` decides whose list something goes to. Screens don't know the difference.
- **Merging** is new and lives in `ComalitoKit`: base, mine and theirs in, one recipe and a list of questions out. Lines are matched by the ids they already have. It also helps one person with two devices, who gets a notice today.
- **Groceries have two clocks,** one for the text and one for the tick. Ticking milk can't undo somebody's "2 gallons". The server moves times from the future back to now, so a phone with a wrong clock can't win forever.
- **While Groceries or This week is open,** the phone asks for changes every 4 seconds if somebody was active in the last two minutes, otherwise every 15. Not when alone, not in the background. An empty answer reads one row.
- An app too old for households doesn't show the shared list. What it adds still arrives there.

## When it goes wrong

| Case | What happens |
|---|---|
| Joined twice, or the reply was lost | The same person and the same invitation: joined once |
| Two people use one link | The first is in, the second reads why not |
| Removed while offline | Changes made since are refused by the household and saved as your own copies |
| Owner deletes a recipe that Beto is editing | Beto is offered the copy, with the edit in it |
| Everybody offline at home | Everything works. It settles when phones are back |
| The connection drops while leaving | Either everything happened or nothing. Tapping again is safe |
| The person who started it deletes the account | The household goes on. The person there longest can remove people |
| Old phone sold without signing out | Signing out all devices ends it, as today |

## Later

- **Notifications,** three at most: somebody joined, somebody is shopping (so you can add the milk), you were asked to cook. These need Apple's push service and a key for it.
- **Hear Mamá tell it,** for everyone at home. It means sending a recording to our server, which Comal promises not to do. Only with a separate yes for each recording.
- **More than one household,** for example parents and a shared flat. The tables allow it. The screens don't, because "which list?" would then be asked every time.
- **Durable Objects,** when polling costs more than it saves.

## Decided against

- **Everyone shares one account:** it is how many families do it today, and then every star, note and deletion is everybody's.
- **All recipes shared, always:** simplest, but then a surprise or a half-written recipe can't be kept to yourself.
- **Asking before changing somebody's recipe:** a cookbook with a doorkeeper doesn't get corrected. Every change has a name and can be put back.
- **Private and shared grocery lists side by side:** the first question in the shop would be which one the milk is on.
- **Roles:** one rule, about removing people, is enough for ten.
- **CloudKit sharing:** a second sync system for the same recipes.
