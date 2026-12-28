# Comal, final design

A recipe is a comal. Each time you cook it, you leave a plate on it. The same iron sits over a gas flame when something is live: your voice, or a timer.

**Rules**
1. **Comal** = a recipe. **Plate** = a meal.
2. **Yellow** = changed. Nothing else.
3. **Blue** = live: flame, running time, text caret. Never a button or a link.
4. **One name per action**, everywhere (see Words).
5. Circles are comals, plates and round controls. People are names, not avatars.

Drawn screens: [cookbook](design/1-cookbook.jpg), [talking](design/2-talking.jpg), [cooking](design/3-cooking.jpg), [meals and publishing](design/4-meals-and-publishing.jpg), [friends](design/5-friends.jpg), before Home replaced it. Home as built: [home](design/6-home.jpg)

## Colour

| Token | Light | Dark | Use |
|---|---|---|---|
| `ground` | #F3F5F2 | #2B2C2A | Screens, sheets |
| `ink` | #151817 | #F2F4F0 | Text, strike bar |
| `secondary` | #535C59 | #B7BDB6 | Supporting text, struck value, older spoken words |
| `fill` | #E4E6E3 | #434542 | Fields, stepper, secondary buttons, status box |
| `line` | #D0D5CF | #4A4D49 | 0.5 pt, in forms and menus only |
| `band` | #D6DDD8 | #1B1C1A | Between posts. Nowhere else |
| `iron` | #17191B | #0E0F0F | Comal. Dark in both appearances |
| `lip` | #4A5255 | #676C67 | Comal rim |
| `onIron` / `ironControl` | #F0F3F1 / #33393C | same | Text and secondary button on iron |
| `action` / `onAction` | #17191B / #FFFFFF | #F2F4F0 / #17191B | Primary button, chosen option, play button |
| `masa` / `onMasa` | #F0C853 / #191500 | same | Changed value |
| `herb` | #2B6530 | #9CCB86 | "Yours since" only |
| `destructive` | #A8261B | #FF9C8C | Report, block, delete |
| `live` | #1650CC | #94BFFF | Caret, running time outside cook mode |
| `flame` / `flameCore` | #1F5FE8 / #A6D0FF | #3B7BFF / #C9E4FF | Jets |
| `port` | #929B98 | #737873 | Unlit jet, decorative |

Lowest text contrast: 5.5:1 light (secondary on fill), 4.7:1 dark (running time on the glass bar; recheck on device). Flame: 5.0 and 3.7, always beside a written time.

**Enamel plate:** face #EEF1EF, well line #C3CBC8, rim by main ingredient: `tomato` #C93A2B (tomato, dried red chile), `herb` #4F7A35 (greens, tomatillo), `bean` #7E5140 (beans, beef, mole), `jamaica` #A83A60 (fruit, sweets), `steel` #5C7F86 (anything else). Set when the recipe is saved; changeable in Edit. Rim colours are used nowhere else.

## Type
SF Pro. **E** = `.fontWidth(.expanded)` semibold. **S** = standard width.

| Role | Face | Size / line | Scales with |
|---|---|---|---|
| Correction | E | 72, 44–46, 28 | fixed until larger than body, then body |
| Meal date | E | 58 / 60 | largeTitle |
| Timer | E | 56 / 58 | largeTitle |
| Recording time | E | 54 / 56 | largeTitle |
| "Done" on the dial | E | 50 / 54 | largeTitle |
| Recipe name | E, tracking -1.6 | 48 / 50, 3 lines, `minimumScaleFactor(0.7)` | largeTitle |
| Cook step | S semibold, tracking -1 | 46 / 50 | largeTitle |
| Initial on a clean comal | E | 40 | fixed |
| Profile name | E | 36 / 42 | largeTitle |
| Screen title, message heading | E | 31 / 40, 31 / 36 | largeTitle |
| Cook ingredients | S regular, amount E 27 | 30 / 38 | title |
| Live transcript | S regular, newest words medium | 25 / 33 | title2 |
| Dish name: post | E | 26 / 31 | title2 |
| Dish name: draft, opened post | E | 24 / 31 | title2 |
| Dish name: list | E | 21 / 25 | title3 |
| Section heading | S semibold | 21 / 26 | title3 |
| Writing lines | S regular, amount E | 19 / 24 | body |
| Post line, replies | S regular | 17 / 24 | body |
| Body, amounts, buttons | S; amounts E; primary button 18 semibold | 17 / 22 | body |
| Supporting | S regular | 15 / 20 | subheadline |

In recipe names, keep *de, con, la, y* with the next word (non-breaking space), then let the scale factor shrink the name: "Salsa verde / de molcajete".

## Space and shape
Margin 20, toolbar margin 16. Amount column 96, gap 14. Rows 40, or 44 when tappable. Corners: capsule buttons, 10 fields, 14 boxes and chosen options, 38 sheets. Buttons: primary 54, secondary 44, on iron 48, finished timer 60. Comals and plates may leave the right edge; text never runs under them. No cards or shadows in content.

## Components

**Plate** `(photo?, rim, label?)`. Photo cropped to a circle found automatically: use the plate's outline if detected, otherwise the centred square. Store centre and radius beside the full photo. 1 pt inner hairline at 12% so white photos keep their edge. No photo: enamel, rim 8.5% of the diameter (4.5 pt minimum), well line 21% in. A label replaces the well line.

**Comal, one plate** `(meal?, initial)`. Everywhere except the recipe screen. Iron, lip 2.2%, newest meal at 0.82 of the diameter. Never cooked: the recipe's first letter in `onIron`, centred in the visible part. List: 108 across, 32 off the edge, rows 98, `ground` gap 3.

**Comal, pile** `(meals, recipeID)`. Recipe screen only, 240 across, 30 off the edge. Newest on top, left of centre; the rest at 137.5° steps from an angle set by the recipe id, so it never rearranges. Opaque, 2 pt iron gap, newest 12 only. Plate radius as a share of the comal's: 1 meal .74, 2 .60, 3 .55, 4–6 .49, 7–9 .45, 10+ .40. A newest plate without a photo carries its date.

**CorrectionMark** `(old?, new?, size)`, all in em.
- **28 pt and up:** old value in `secondary`, struck by an `ink` bar 0.11 thick, overhanging 0.16, `ground` outline 0.045, falling left to right at 27° (8° over three characters). A rising bar hides 2, 4 and 7. Gap 0.3. New value on `masa`, padding 0.03 / 0.22, corner 0.16.
- **Under 28 pt:** the new value on `masa` only. Beneath the ingredient: "Was 4. Mamá said more, 3 May".
- Added: patch and the word "added". Removed: struck value and "removed".
- 72 Writing, Why, Change for next time · 44–46 draft · 28 Changes · 19 ingredient rows.
- Never in cook mode, in the Recipes list, or while servings are scaled. Marking never reorders ingredients.

**FlameRing** `(.voice(level) | .low | .timer(remaining) | .off)`. Flat tongues, two fills, iron drawn over their feet.
- Voice: 28 jets over an arc, on a disc of radius 252 centred 46 below the screen. about 20 to 70 visible, highest at the top.
- Low: the same jets, about 25 visible. They flicker unevenly and a draught leans them along the ring, so it always looks lit. `SmallBurner` is this at icon size.
- Timer: 60 jets on radius 120. Redraw **once a second**, no flicker. They go out clockwise from the top.
- Off: one dot per jet.

**HearButton** `(text, time)`. 44 round play button, text, time. The whole row is the target. "Hear Mamá tell it, 4:12". Hidden if there is no recording; then show "from Mamá".

**AmountRow** `(amount, name, note?)`. Shared baseline. If the amount is wider than its column it moves above the name. If no ingredient has an amount, there is no amount column.

**StatusBox** `(icon, title, text, actions)`. `fill`, corner 14. Publishing states and offline. Its buttons are `ground`, since a grey one would disappear.

**Bars.** Liquid Glass on toolbars, tab bar, search and the timer bar only. Titles `.inlineLarge`. Tabs: Home, Recipes, Meals, Groceries, `Tab(role: .search)`. Above the tab bar on Home, Recipes and Meals sits one action, Talk. On Home it shrinks to a round button above Search while somebody reads on, and comes back when they scroll up or reach the end. Photos pass under Home's bars all the time, so `ground` covers the title's area and fades in at the bottom, instead of the system's haze, which turns grey or white with each photo. A running timer replaces it: "Arroz con pollo, step 4", then the time; tap to return. A finished one says Done, with Stop. A paused one is `ink`, not blue, has Stop too, and waits above Talk instead of replacing it. It is a `safeAreaBar` on each tab's first screen, since `tabViewBottomAccessory` can't be hidden on the screens below. On Groceries a field, "Add something", is in Talk's place, with any timer above it. Not on Search, where the keyboard needs the room, nor on first run. Recipe, edit and cook screens hide the tab bar.

## Screens

**Welcome.** Once, before anything else, also for people who already had the app. It asks people to sign in so that Comal's server writes their recipes.
- "Everything you cook, in one place", then what Comal does in three points: say it, save it from anywhere, plan the week and shop once. Then, smaller, what signing in adds and what is sent for it.
- "Write it again" and Settings make only the server's case: clear recipes from long stories; it gets your words, not your voice; safe if you lose your phone.
- On the iron: the system's Sign in with Apple button, white, and "Not now", which says what happens instead: the iPhone writes them.
- Everything that is sent, and who runs the model, is on the screen before the button. No other pages, no notification request.
- Signed in already: "Use Comal’s server" instead of the Apple button.

**First run.** The whole comal is the Talk button. It moves to the bottom of the screen and lights. Link, Photos, Import memo and Type sit below because the + menu is easy to miss on an empty screen.

**Home.** The app opens here, except for someone new who has nothing saved and no account: they start on Recipes, where the whole screen is Talk.
- *Header:* Add a meal and You. Then one row for today's planned dish, "Tonight, Mamá cooks", gone once it is cooked.
- *A post* is always the same four things: who and what happened, a round picture 330 across, the dish with one line about it, then Like and replies. A meal is its plate, a recipe is its comal. What happened is "cooked this", "cooked your recipe", "shared a recipe" or "shared a recipe based on yours".
- *A band* 10 high, edge to edge, ends every post. No cards, no lines inside a post, no replies in the list. That is what makes the beginning and the end obvious.
- Only what can be done to the post is on it. Make it mine and Plan it are on the opened post.
- Newest first, and it ends: "You’re caught up".
- Your own post says when followers can't see it yet, and why.

**Opened post.** The dish small beside its words, then Make it mine, Plan it and a heart. If it is yours already: Open the recipe. Without a recipe: Like, alone. Who likes it is one sentence: "You, Dani Ruiz and 2 others like this".
- *Replies:* name and time on one line, the words under it. A thin line between conversations, answers indented beside a 3 pt rule, one level only. The bubble answers that person, and what they said stays in sight above the keyboard.
- *The field* is docked. Its round button is a camera until something is written: reply with your plate.
- Hold a reply to remove, report or block. The author of the post can remove any reply on it.

**Recipes.** Six rows. Unfinished recordings wait above them. One being written shows a small burner and what is happening: "Writing, 6 lines so far". Sort: last opened, most cooked, name. + holds From a link, From photos or video, Import memo and Type.

**Search.** Name, person, ingredient, notes, meal notes, and recipes of people you follow. A match outside the name is quoted under it.

**Recipe.** Pile, "Cooked 7 times" (opens those meals), name, HearButton, publishing state if any, servings, ingredients, steps with durations as text, notes, Changes. Never cooked: no comal, the name moves to the top. Without steps, Start cooking becomes Add a meal. While the pile scrolls under the bar, plain `ground` stays behind the clock and battery.

**Talking.** Only the words, anchored above the flame; newest phrase in `ink`, the rest in `secondary`, older lines scrolling off the top. Nothing to tap but Pause, Done and Cancel. Cancel asks "Delete this recording?".

**Writing the recipe.** About 15 seconds for each minute of talking, longer the first time, when English and Spanish have to download. Nobody has to wait here, and the screen says so.
- It is never blank: what is happening, then the words as they are heard, then the recipe's lines in order.
- On the iron: how far it is ("Listening, 0:48 of 1:54") and "Do something else".
- The name appears only once it is certain, which can be at the very end.
- A correction opens at 72 with its quote and play button, and stays open until writing ends. Then it becomes the draft.
- The first time, the system asks to allow notifications here, where the reason is on screen. If the answer is no, the text stops promising one.

**Notifications.** Only about a recording, and never about the one on screen. Tapping opens it. If something typed isn't saved yet, it opens once that is saved or discarded.
- *Ready:* the dish, and how many lines to check.
- *Needs you:* nothing understood, this iPhone can't write it, or no connection for the language download.
- *Isn't finished:* the system stopped the work. Opening Comal continues it.

**Check the recipe.** From and Serves first, blank if not said. Then lines, 44 tall, tap to edit.
- *Name nobody said:* under the name, where it comes from, then "Keep it" (chosen) and "Change it", or "Use “…”" when there is a second suggestion. Editing the name answers it.
- *Corrected:* "Keep 3" (chosen) or "Use 2".
- *Unsure:* no yellow. What is missing, the moment, "Add an amount" or "Keep “some”".
- Answered lines collapse to a normal row with Undo until you save.
- Every line has a quiet minus to remove it. Removed, it is struck through with Undo until you save. "Add ingredient" and "Add step" end each list.
- Save always works. Open lines are saved as shown and stay open.
- *Written by the iPhone:* at the end, "Not quite right?" with "Write it again", which uses the server and asks to sign in if needed. It says that changes made here are replaced.
- "Keep for later" keeps the answers and edits too. So does leaving the app.

**When it goes wrong**

| Case | What it offers |
|---|---|
| Microphone off | Open Settings, Type |
| Stopped by a call | Keep talking (adds to the same recording), Write the recipe |
| Nothing understood | The words heard, the recording, Talk, Type |
| Stopped halfway | Go on. It also continues by itself when the app opens |
| Apple Intelligence is off, or still downloading | What to do, Try again, and the same choices as below. Continues by itself |
| Couldn't write this one | Try again, and the same choices as below |
| Server allowed but not answering, and no Apple Intelligence | Try again, Write it yourself. Continues by itself when the app opens |
| No Apple Intelligence | The exact words to be sent, Send the words, Write it yourself |

Write it yourself: transcript above, form below. Tap a word to hear it from there. With the keyboard up the transcript shrinks to three lines.

**Import memo.** Comal registers as an app that opens audio, so it appears in the share sheet. "Choose a file" opens the document picker. Then straight to Writing.

**Save from anywhere.** Three ways in, one way on: Writing, then Check the recipe.
- *Share sheet:* "Saved to Comal" with the dish's or site's name, and Done. If something can't be saved, it says what it was shared as, so a screenshot is enough to fix it. Comal opens the recipe the next time it is open.
- *From a link:* one field, Paste, and the two steps for sharing, since that is quicker.
- *From photos or video:* take photos of paper, or choose up to 6. One video at a time.
- A page that spells out its recipe is copied exactly and is ready in seconds. Everything else is written from the caption, subtitles or words shown.
- "Saved from recipetineats.com" stays on the recipe and opens the page. Share sends that page.
- A caption that says where the recipe is ("on my blog") is followed there, and that recipe is copied. The recipe then links to the blog, with "Found on instagram.com" underneath. So is a "link in bio", through the cook's profile. A recipe in the cook's own comment counts as theirs. Otherwise the page's video is watched: "Watching the video".
- *Nobody tells the recipe:* "The video doesn’t say how to make it". It shows the very pictures that would be sent and asks once: "Work it out" or "Write it yourself". Settings changes the answer.
- A recipe worked out from pictures says so above its lines, with a link to the cook's own if it was found, and keeps that in its notes. Its amounts are estimates.
- No recipe found: the link is kept, with Open the page, Try again and Write it yourself. Every word that was found is shown, never cut short.

**Cook mode.** Screen stays awake. The dial shows only on a step with a duration.
- *Not started:* unlit ring, Start.
- *Running:* lit ring, Pause.
- *Finished:* the disc turns white with an iron edge, "Done", time since; Next is replaced by "1 more minute" and "Stop". Sound and haptic repeat until Stop, also on the lock screen.
- *Another step:* the running timer becomes an iron bar above the buttons. Several timers stack, soonest at the bottom. Tapping another recipe's bar goes to that recipe. A finished one has Stop.
- *Other servings:* "Serves 12" under the step number, whenever the amounts differ from the written ones. A timer remembers them.
- The last step says "Finish" and opens Add a meal.

**Add a meal.** Nothing is required: a photo alone is saved as Breakfast, Lunch or Dinner, by the time. Photo cropped for you; Adjust opens the crop. "Change for next time" opens in place: ingredient, new amount, why. One Save does both. Stars are outlined until given.
- *Who sees this plate:* Only me, the household by name, or People who follow me. It starts at home, or with only you. The last one says that anyone can follow you and that Comal checks it first. Not shown without an account.
- *Say something about it* is what they read. Stars and the note are under "Only for you".
- Closing asks "Discard your changes?" once something was entered.

**Edit recipe.** Save asks "Why did you change it?" once, and only if an amount, ingredient or step changed. Lines have the system's handles for moving and red buttons for removing.

**Meals, This week.** The date large on the left, dishes beside it, seven days from today and "Show next week". A planned dish waits on its comal with its first letter; once cooked, its plate is there. That is the only difference, so nothing needs ticking off.
- An empty day is a plus. It opens your recipes with a field that also takes anything: "Leftovers".
- *Fill the week:* dinners you gave stars and haven't had lately, no two alike in a row, none twice. Undo stays until you leave. "Something else" swaps one. No model is involved.
- *Groceries:* everything the week needs, ticked, except what most kitchens have. Untick what you have.
- *Cooked it:* today and up to three days back. Opens Add a meal with the day and dish filled in.

**Meals, Cooked.** Newest meal large, then all others in three columns of 108, newest first, date under each, by month. No empty days. A plate without a photo carries the dish name. Tap opens the meal.

**Groceries.** Aisles in the order most shops are walked: produce, bakery, meat, dairy, pantry, spices, frozen, drinks, cleaning and paper. The same food for several recipes is one line, added up, with the dishes underneath.
- The whole row ticks. Ticked things move to "In the basket", struck, with Clear.
- The field stays open after each thing. "milk, eggs, 2 lb limes" is three things.
- Hold or swipe a line: Edit, Move to another aisle (remembered for next time), Keep apart when two things were put together, Remove.
- Share sends the list as text.
- On a recipe, "Add to groceries" is under the ingredients, for the servings shown. Afterwards it says "On your groceries" and opens the list.

**Household.** [household.md](household.md) says what is shared and how each screen behaves. Everyone is a name, never a picture. The household's name is under the titles Groceries and Meals. *Our cookbook* is a filter on Recipes. The flame on Groceries means somebody is shopping right now; a changed amount gets the yellow patch.

**Who can see this.** Default Only me. The other choices are Our cookbook, for people who share a kitchen, and Anyone. All lists rewrite with the choice. A recipe saved from a page has no Anyone: it says whose it is and offers Share the page. If there are photos, add "One photo, which you choose".
- *Being checked:* only you see it.
- *Public:* shown on the recipe and in your profile. The public photo is already chosen. The button appears only when something differs, as Publish changes.
- *Not published:* the reason, what to do, Edit and Publish.

**Sign in with Apple.** Asked once at Welcome. After that only at Publish, Follow, Like, Reply, Make it mine or Write it again; the heading names which: "Sign in to follow Rosa Medina". Then the action finishes by itself. Use the system button.

**Somebody's recipe.** Their one published plate, no comal. After Make it mine it becomes **your copy**: your own comal, "Yours, from Rosa Medina", What you changed, Edit. It starts as Only me.

**You.** Following and Followers, with Follow or Block beside each name. Then the household, Settings, and public recipes with their state. Other people see only the ones marked Public.

**Settings.** "Who writes your recipes": Comal’s server or This iPhone. Delete account asks first and repeats what goes and what stays.

## Words
Talk · Import memo · Type · Save · Start cooking · Add a meal · Make it mine, then "Yours since" · Like, then "Liked" · Reply · Who sees this plate · People who follow me · Publish, then "Public" · Only me · Anyone · Changes. This week · Cooked · Plan it · Cooked it · Fill the week · Groceries · Add to groceries · In the basket. Share your kitchen · Our cookbook · Only mine · At the table · Who cooks · Invite · Leave. Never fork, post, version, AI or transcript. Never group, team, member, admin, role or permission. Do not guess anyone's pronouns.

## Motion

| Moment | Motion | Reduce Motion |
|---|---|---|
| Tap Talk | Comal slides down, jets light from the centre, 0.5 s | Cross-fade |
| Writing | Low jets flicker and sway | Still jets |
| Voice | Jet height follows level, 80 ms smoothing | Three fixed heights |
| Done | Jets drop to low; words fade as lines arrive, 0.3 s | Cross-fade |
| Correction | Bar crosses 0.18 s, patch wipes in 0.22 s, light haptic | Cross-fade |
| Answered line | Collapses to its row, 0.3 s | Cut |
| Timer ends | Disc inverts, 0.3 s | Cut |
| Meal saved | The new plate lands on the comal, 0.4 s, firm haptic | Cross-fade |
| List to recipe | System zoom from the comal | Cross-fade |

## Accessibility
- **Accessibility sizes** (last screen in [cookbook](design/1-cookbook.jpg)): no comal on the recipe; amount above name; HearButton wraps beside its play button. List comals 72, no overlap. Meals in one column. Cook step scrolls, and the dial becomes a bar with time and one button. Transcript keeps its newest words visible.
- **VoiceOver:** "Arroz con pollo, from Mamá, cooked 7 times". "Garlic cloves, 5, was 4. Mamá said more, 3 May". Comals are hidden. Do not speak while recording. Timer: each minute, then the last ten seconds.
- **Increase Contrast:** `secondary` becomes `ink`.
- Colour is never the only sign: strike, "Was 4", "added", tick, written time.

## Promises the copy makes
The app and server must keep these true: only the words are sent, never the recording, photo or whole video, only after people agree, and they aren’t kept; pictures from a video are sent only after a separate yes; reports are not disclosed to the author; every recipe, every meal shown to followers and every reply people outside a household can read is checked first; stars and notes are never shown to anybody; what is said at home stays at home; deleting the account leaves recipes on the iPhone.

## Weakest points
1. Without photos, the list is a column of near-identical enamel plates. Names do the work.
2. Talk, in solid iron, outweighs what is on Home and Meals until somebody scrolls.
3. Without notifications, a reply waits until the app is opened.
4. Recipe screens show five or six ingredients before scrolling, fewer with a publishing state.

Drawn sizes use CSS `font-stretch: 150%` for Expanded. Icons, glass and the Apple button are stand-ins. The food photos are CC0, from StockSnap, rawpixel and WordPress Photos.
