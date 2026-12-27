import { constraintFailed } from './errors'

/**
 * The SQL behind a shared kitchen. Rules that hold everywhere:
 * - A person is in one household at most: the row in `household_members` without `left_at`.
 * - Membership is checked inside the same batch (a transaction) as the write it allows.
 * - Rows get `counter + 1, + 2, …`, and `catchUp` then moves the counter past them. Gaps are fine, repeats are not.
 */

/** SQL for the household this person is in now, or NULL. Pass a numbered parameter or a column. */
export const homeOf = (user: string) =>
  `(SELECT household_id FROM household_members WHERE user_id = ${user} AND left_at IS NULL)`

/** SQL for whose list a person's groceries and plans go to: the household's, or their own. */
export const listOf = (user: string) => `COALESCE(${homeOf(user)}, ${user})`

/** SQL that is true if a person may see and change a recipe because it is in their household's cookbook. */
export const isAtHome = (recipe: string, user: string) =>
  `EXISTS (SELECT 1 FROM household_recipes WHERE recipe_id = ${recipe} AND removed_at IS NULL
             AND household_id = ${homeOf(user)})`

const seqOf = (household: string) => `(SELECT seq FROM households WHERE id = ${household})`

/** SQL for a new random UUID (version 4). */
const NEW_ID = `lower(hex(randomblob(4)) || '-' || hex(randomblob(2)) || '-4' || substr(hex(randomblob(2)), 2) || '-'
  || substr('89AB', 1 + (random() & 3), 1) || substr(hex(randomblob(2)), 2) || '-' || hex(randomblob(6)))`

type HouseholdTable =
  | 'household_members'
  | 'household_recipes'
  | 'household_versions'
  | 'household_plates'

/** Moves a household's counter past the rows just written. */
export const catchUp = (db: D1Database, household: string, table: HouseholdTable | 'entries') =>
  db
    .prepare(
      `UPDATE households SET seq = MAX(seq, (SELECT COALESCE(MAX(seq), 0) FROM ${table}
         WHERE ${table === 'entries' ? 'user_id' : 'household_id'} = ?1)) WHERE id = ?1`,
    )
    .bind(household)

export type Home = { household_id: string; started_by: string }

export const homeFor = (db: D1Database, userId: string) =>
  db
    .prepare(
      `SELECT m.household_id, h.started_by FROM household_members m JOIN households h ON h.id = m.household_id
       WHERE m.user_id = ? AND m.left_at IS NULL`,
    )
    .bind(userId)
    .first<Home>()

/**
 * Makes a batch fail unless its condition holds, by writing NULL where it isn't allowed.
 * `condition` is SQL for this person's id, or NULL.
 */
export function guard(db: D1Database, condition: string, ...values: (string | number)[]) {
  return db
    .prepare(
      `INSERT INTO applied_changes (user_id, change_id) VALUES (${condition}, 'home:' || ${NEW_ID})`,
    )
    .bind(...values)
}
export const guardFailed = (error: unknown) => constraintFailed(error, 'applied_changes.user_id')

/**
 * What makes two groceries, or two planned meals, the same one. A copy made on leaving keeps all of it, except who
 * cooked a meal, unless it was the person who leaves.
 */
const SAME_GROCERY = ['name', 'amount', 'checked', 'addedAt'].map((key) => `content ->> '$.${key}'`)
const SAME_PLAN = [`content ->> '$.day'`, `content ->> '$.title'`]
const COOKED_BY = `COALESCE(content ->> '$.cookedBy', '')`

/**
 * A person's own list becomes part of the household's. What is there already stays out, so somebody who left and
 * comes back doesn't double it.
 */
export const moveEntriesIn = (db: D1Database, userId: string, household: string) => [
  db
    .prepare(
      `UPDATE entries
       SET deleted_at = ?3, seq = (SELECT seq FROM users WHERE id = ?1) + twice.position
       FROM (SELECT id AS twice_id, row_number() OVER (ORDER BY seq) AS position FROM entries
             WHERE user_id = ?1 AND deleted_at IS NULL AND CASE type
               WHEN 'grocery' THEN (${SAME_GROCERY.join(', ')}) IN
                 (SELECT ${SAME_GROCERY.join(', ')} FROM entries
                  WHERE user_id = ?2 AND type = 'grocery' AND deleted_at IS NULL)
               ELSE (${SAME_PLAN.join(', ')}, ${COOKED_BY}) IN
                 (SELECT ${SAME_PLAN.join(', ')}, ${COOKED_BY} FROM entries
                  WHERE user_id = ?2 AND type = 'plan' AND deleted_at IS NULL
                  UNION ALL SELECT ${SAME_PLAN.join(', ')}, '' FROM entries
                  WHERE user_id = ?2 AND type = 'plan' AND deleted_at IS NULL)
             END) AS twice
       WHERE id = twice.twice_id`,
    )
    .bind(userId, household, Date.now()),
  db
    .prepare(
      `UPDATE users SET seq = MAX(seq, (SELECT COALESCE(MAX(seq), 0) FROM entries WHERE user_id = ?1))
       WHERE id = ?1`,
    )
    .bind(userId),
  db
    .prepare(
      `UPDATE entries
       SET user_id = ?2, seq = ${seqOf('?2')} + own.position, content = json_set(content, '$.addedBy', ?1)
       FROM (SELECT id AS own_id, row_number() OVER (ORDER BY seq) AS position FROM entries
             WHERE user_id = ?1 AND deleted_at IS NULL) AS own
       WHERE id = own.own_id`,
    )
    .bind(userId, household),
  catchUp(db, household, 'entries'),
]

/** Which plates to work out again: those of one meal, one person or one recipe. */
type Scope = { meal: string } | { user: string } | { recipe: string }

/**
 * Decides which plates a household sees on its recipes: dishes from the cookbook, cooked since the person joined. What
 * they chose for that one meal counts first, then whether they show plates at all. The only place that decides it, so every caller ends with the same plates.
 */
export function refreshPlates(db: D1Database, home: string, bound: string, scope: Scope) {
  const [mine, theirs, id] =
    'meal' in scope
      ? ['m.id', 'meal_id', scope.meal]
      : 'user' in scope
        ? ['m.user_id', 'user_id', scope.user]
        : ['r.recipe_id', 'recipe_id', scope.recipe]
  const shown = `
    FROM household_members p JOIN meals m ON m.user_id = p.user_id
      JOIN household_recipes r ON r.household_id = p.household_id AND r.removed_at IS NULL
        AND r.recipe_id = m.content ->> '$.recipeId'
    WHERE p.household_id = ${home} AND p.left_at IS NULL AND m.deleted_at IS NULL
      AND CASE WHEN m.content ->> '$.audience' IS NULL THEN p.shows_plates = 1 AND m.content ->> '$.hidden' IS NOT 1
          ELSE m.content ->> '$.audience' <> 'me' END AND m.content ->> '$.cookedAt' >= p.joined_at`
  const catchUpHere = db
    .prepare(
      `UPDATE households SET seq = MAX(seq, (SELECT COALESCE(MAX(seq), 0) FROM household_plates
         WHERE household_id = ${home})) WHERE id = ${home}`,
    )
    .bind(bound)
  return [
    db
      .prepare(
        `UPDATE household_plates SET removed_at = ?3, photo_id = NULL, seq = ${seqOf('household_id')} + gone.position
         FROM (SELECT meal_id AS gone_id, row_number() OVER (ORDER BY meal_id) AS position FROM household_plates
               WHERE household_id = ${home} AND removed_at IS NULL AND ${theirs} = ?2
                 AND meal_id NOT IN (SELECT m.id ${shown} AND ${mine} = ?2)) AS gone
         WHERE household_id = ${home} AND meal_id = gone.gone_id`,
      )
      .bind(bound, id, Date.now()),
    catchUpHere,
    db
      .prepare(
        `INSERT INTO household_plates
           (household_id, meal_id, user_id, recipe_id, photo_id, crop, title, cooked_at, removed_at, seq)
         SELECT p.household_id, m.id, m.user_id, r.recipe_id, m.photo_id, m.content -> '$.crop', m.content ->> '$.title',
                m.content ->> '$.cookedAt', NULL,
                ${seqOf('p.household_id')} + row_number() OVER (ORDER BY m.content ->> '$.cookedAt', m.id)
         ${shown} AND ${mine} = ?2
         ON CONFLICT (household_id, meal_id) DO UPDATE
         SET recipe_id = excluded.recipe_id, photo_id = excluded.photo_id, crop = excluded.crop,
             title = excluded.title, cooked_at = excluded.cooked_at, removed_at = NULL, seq = excluded.seq`,
      )
      .bind(bound, id),
    catchUpHere,
  ]
}

/**
 * Everything that happens when somebody leaves, in one transaction, so nobody is ever half gone:
 * - They get their own copy of every recipe in the cookbook that wasn't theirs, and of the week and the groceries.
 * - Their recipes stay behind as copies that belong to whoever has been there longest.
 * - Their plates and open invitations end. The last person to leave closes the household.
 *
 * `erases` is for a deleted account: nothing is copied for it and its name is forgotten.
 * Fails on `guard` if the person isn't there any more, which means it has already happened.
 */
export function leave(
  db: D1Database,
  person: string,
  household: string,
  { erases = false }: { erases?: boolean } = {},
): D1PreparedStatement[] {
  const now = Date.now()
  const move = crypto.randomUUID()
  // ?1 person, ?2 household, ?3 this move, ?4 now. Every statement names those it needs.
  const run = (sql: string, ...values: (string | number)[]) => db.prepare(sql).bind(...values)
  const heir = `(SELECT user_id FROM household_members WHERE household_id = ?2 AND left_at IS NULL
                 ORDER BY joined_at, user_id LIMIT 1)`
  const copyOf = (recipe: string, whose: string) =>
    `(SELECT copy_id FROM household_copies
      WHERE move_id = ?3 AND recipe_id IS NULL AND source_id = ${recipe} AND user_id ${whose})`
  const catchUpPeople = (table: 'recipes' | 'recipe_versions') =>
    run(
      `UPDATE users SET seq = MAX(seq, (SELECT COALESCE(MAX(seq), 0) FROM ${table} WHERE user_id = users.id))
       WHERE id IN (SELECT user_id FROM household_copies WHERE move_id = ?)`,
      move,
    )

  return [
    guard(
      db,
      '(SELECT user_id FROM household_members WHERE user_id = ? AND household_id = ? AND left_at IS NULL)',
      person,
      household,
    ),
    run(
      `UPDATE household_members SET left_at = ?3, seq = ${seqOf('?2')} + 1 ${erases ? ', name = NULL' : ''}
       WHERE user_id = ?1 AND household_id = ?2`,
      person,
      household,
      now,
    ),
    catchUp(db, household, 'household_members'),
    run(
      `UPDATE households SET started_by = COALESCE(${heir}, started_by), closed_at = CASE WHEN ${heir} IS NULL THEN ?3 END
       WHERE id = ?2 AND (started_by = ?1 OR ${heir} IS NULL)`,
      person,
      household,
      now,
    ),
    run(
      `UPDATE household_invites SET cancelled_at = ?3
       WHERE household_id = ?2 AND used_at IS NULL AND cancelled_at IS NULL AND (invited_by = ?1 OR ${heir} IS NULL)`,
      person,
      household,
      now,
    ),

    // Recipes: which copies are needed, and for whom.
    run(
      `INSERT INTO household_copies (move_id, source_id, copy_id, recipe_id, user_id, position)
       SELECT ?3, id, ${NEW_ID}, NULL, owner, row_number() OVER (ORDER BY id)
       FROM (SELECT r.id, CASE WHEN r.user_id = ?1 THEN ${heir} ${erases ? '' : 'ELSE ?1'} END AS owner
             FROM household_recipes c JOIN recipes r ON r.id = c.recipe_id
             WHERE c.household_id = ?2 AND c.removed_at IS NULL)
       WHERE owner IS NOT NULL`,
      person,
      household,
      move,
    ),
    run(
      `INSERT INTO household_copies (move_id, source_id, copy_id, recipe_id, user_id, position)
       SELECT ?2, v.version_id, ${NEW_ID}, c.copy_id, c.user_id, row_number() OVER (ORDER BY v.seq)
       FROM household_copies c JOIN household_versions v ON v.recipe_id = c.source_id AND v.household_id = ?1
       WHERE c.move_id = ?2 AND c.recipe_id IS NULL`,
      household,
      move,
    ),
    run(
      `INSERT INTO recipe_versions
         (id, recipe_id, user_id, parent_id, schema, content, reason, created_at, seq, author_id)
       SELECT c.copy_id, c.recipe_id, c.user_id,
              (SELECT p.copy_id FROM household_copies p WHERE p.move_id = ?1 AND p.source_id = v.parent_id),
              v.schema, v.content, v.reason, v.created_at, u.seq + c.position, COALESCE(v.author_id, v.user_id)
       FROM household_copies c JOIN recipe_versions v ON v.id = c.source_id JOIN users u ON u.id = c.user_id
       WHERE c.move_id = ?1 AND c.recipe_id IS NOT NULL`,
      move,
    ),
    catchUpPeople('recipe_versions'),
    run(
      `INSERT INTO recipes (id, user_id, version_id, created_at, updated_at, seq, copied_from)
       SELECT c.copy_id, c.user_id, v.copy_id, r.created_at, r.updated_at, u.seq + c.position, r.id
       FROM household_copies c JOIN recipes r ON r.id = c.source_id JOIN users u ON u.id = c.user_id
         JOIN household_copies v ON v.move_id = ?1 AND v.source_id = r.version_id
       WHERE c.move_id = ?1 AND c.recipe_id IS NULL`,
      move,
    ),
    catchUpPeople('recipes'),

    // The copies that stay take the old recipes' place in the cookbook.
    run(
      `INSERT INTO household_versions (household_id, version_id, recipe_id, seq)
       SELECT ?2, copy_id, recipe_id, ${seqOf('?2')} + position FROM household_copies
       WHERE move_id = ?3 AND recipe_id IS NOT NULL AND user_id <> ?1`,
      person,
      household,
      move,
    ),
    catchUp(db, household, 'household_versions'),
    run(
      `INSERT INTO household_recipes (household_id, recipe_id, seq)
       SELECT ?2, copy_id, ${seqOf('?2')} + position FROM household_copies
       WHERE move_id = ?3 AND recipe_id IS NULL AND user_id <> ?1`,
      person,
      household,
      move,
    ),
    catchUp(db, household, 'household_recipes'),
    run(
      `UPDATE household_recipes SET removed_at = ?4, replaced_by = c.copy_id, seq = ${seqOf('?2')} + c.position
       FROM household_copies c
       WHERE c.move_id = ?3 AND c.source_id = household_recipes.recipe_id AND c.recipe_id IS NULL AND c.user_id <> ?1
         AND household_id = ?2`,
      person,
      household,
      move,
      now,
    ),
    catchUp(db, household, 'household_recipes'),

    // The week and the groceries: a copy for the one who leaves. The others keep theirs, about the right recipes.
    ...(erases
      ? []
      : [
          run(
            `INSERT INTO entries (id, user_id, type, schema, content, updated_at, seq)
             SELECT ${NEW_ID}, ?1, type, schema,
                    json_remove(json_set(content, '$.recipeId',
                      COALESCE(${copyOf(`content ->> '$.recipeId'`, '= ?1')}, content ->> '$.recipeId')),
                      '$.addedBy', '$.changedBy', '$.checkedBy', '$.cookId',
                      CASE content ->> '$.cookedBy' WHEN ?1 THEN '$.addedBy' ELSE '$.cookedBy' END),
                    updated_at, (SELECT seq FROM users WHERE id = ?1) + row_number() OVER (ORDER BY seq)
             FROM entries WHERE user_id = ?2 AND deleted_at IS NULL`,
            person,
            household,
            move,
          ),
          run(
            `UPDATE users SET seq = MAX(seq, (SELECT COALESCE(MAX(seq), 0) FROM entries WHERE user_id = ?1))
             WHERE id = ?1`,
            person,
          ),
        ]),
    run(
      `UPDATE entries SET content = json_set(content, '$.recipeId', moved.copy_id), seq = ${seqOf('?2')} + moved.position
       FROM (SELECT e.id AS entry_id, c.copy_id, row_number() OVER (ORDER BY e.seq) AS position
             FROM entries e JOIN household_copies c ON c.move_id = ?3 AND c.source_id = e.content ->> '$.recipeId'
             WHERE e.user_id = ?2 AND e.deleted_at IS NULL AND c.recipe_id IS NULL AND c.user_id <> ?1) AS moved
       WHERE id = moved.entry_id`,
      person,
      household,
      move,
    ),
    catchUp(db, household, 'entries'),

    // Plates: theirs go with them. The others' stay on the copy.
    run(
      `UPDATE household_plates
       SET recipe_id = COALESCE(${copyOf('household_plates.recipe_id', '<> ?1')}, recipe_id),
           removed_at = CASE WHEN user_id = ?1 THEN ?4 ELSE removed_at END,
           photo_id = CASE WHEN user_id = ?1 THEN NULL ELSE photo_id END,
           seq = ${seqOf('?2')} + changed.position
       FROM (SELECT meal_id AS changed_id, row_number() OVER (ORDER BY meal_id) AS position FROM household_plates
             WHERE household_id = ?2 AND removed_at IS NULL
               AND (user_id = ?1 OR recipe_id IN (SELECT source_id FROM household_copies
                                                  WHERE move_id = ?3 AND recipe_id IS NULL AND user_id <> ?1)))
         AS changed
       WHERE household_id = ?2 AND meal_id = changed.changed_id`,
      person,
      household,
      move,
      now,
    ),
    catchUp(db, household, 'household_plates'),
    run('DELETE FROM household_copies WHERE move_id = ?', move),
  ]
}
