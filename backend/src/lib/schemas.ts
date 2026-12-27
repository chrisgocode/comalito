import { z } from 'zod'

/** The newest record layout this server understands. Raise it together with `SyncSchema.current` in ComalitoKit. */
export const CURRENT_SCHEMA = 2

export const uuid = z.uuid().transform((id) => id.toLowerCase())
const milliseconds = z.int().min(0)

export const recipeContent = z.object({
  title: z.string().trim().min(1).max(200),
  from: z.string().max(100).nullish(),
  servings: z.int().min(1).max(999).nullish(),
  ingredients: z
    .array(z.object({ id: uuid, amount: z.string().max(60), name: z.string().max(300) }))
    .max(200),
  steps: z
    .array(
      z.object({
        id: uuid,
        text: z.string().max(4000),
        minutes: z.int().min(0).max(10_080).nullish(),
      }),
    )
    .max(200),
  notes: z.string().max(10_000),
  rim: z.string().max(20),
  /** The page it was saved from. Since schema 2. */
  link: z
    .url({ protocol: /^https?$/ })
    .max(2000)
    .nullish(),
})
export type RecipeContent = z.infer<typeof recipeContent>

export const crop = z.object({
  x: z.number().min(0).max(1),
  y: z.number().min(0).max(1),
  radius: z.number().min(0).max(1),
})

export const mealContent = z.object({
  recipeId: uuid.nullish(),
  versionId: uuid.nullish(),
  title: z.string().trim().min(1).max(200),
  cookedAt: milliseconds,
  stars: z.int().min(1).max(5).nullish(),
  note: z.string().max(5000),
  crop: crop.nullish(),
  rim: z.string().max(20),
})

export const groceryContent = z.object({
  name: z.string().trim().min(1).max(300),
  amount: z.string().max(60),
  aisle: z.string().max(20),
  checked: z.boolean(),
  recipeId: uuid.nullish(),
  recipeTitle: z.string().max(200).nullish(),
  planId: uuid.nullish(),
  addedAt: milliseconds,
})

export const planContent = z.object({
  day: z.iso.date(),
  recipeId: uuid.nullish(),
  title: z.string().trim().min(1).max(200),
  servings: z.int().min(1).max(999).nullish(),
  groceriesAdded: z.boolean(),
})

const schema = z.int().min(1).max(CURRENT_SCHEMA)

export const change = z.discriminatedUnion('type', [
  z.object({
    type: z.literal('recipe.save'),
    id: uuid,
    recipeId: uuid,
    version: z.object({
      id: uuid,
      parentId: uuid.nullish(),
      schema,
      content: recipeContent,
      reason: z.string().max(500).nullish(),
      createdAt: milliseconds,
    }),
    forkedFrom: z.object({ recipeId: uuid, versionId: uuid }).nullish(),
  }),
  z.object({ type: z.literal('recipe.delete'), id: uuid, recipeId: uuid }),
  z.object({ type: z.literal('recipe.restore'), id: uuid, recipeId: uuid }),
  z.object({
    type: z.literal('meal.save'),
    id: uuid,
    mealId: uuid,
    schema,
    photoId: uuid.nullish(),
    content: mealContent,
    updatedAt: milliseconds,
  }),
  z.object({ type: z.literal('meal.delete'), id: uuid, mealId: uuid }),
  z.object({
    type: z.literal('grocery.save'),
    id: uuid,
    entryId: uuid,
    schema,
    content: groceryContent,
    updatedAt: milliseconds,
  }),
  z.object({
    type: z.literal('plan.save'),
    id: uuid,
    entryId: uuid,
    schema,
    content: planContent,
    updatedAt: milliseconds,
  }),
  z.object({ type: z.literal('entry.delete'), id: uuid, entryId: uuid }),
])
export type Change = z.infer<typeof change>

/** One line of "What changed, and why" that the author chose to publish with the recipe. */
export const publicChange = z.object({
  name: z.string().max(4000),
  old: z.string().max(4000).nullish(),
  new: z.string().max(4000).nullish(),
  reason: z.string().max(500).nullish(),
  at: milliseconds,
})

export const publishRequest = z.object({
  versionId: uuid,
  photoId: uuid.nullish(),
  crop: crop.nullish(),
  changes: z.array(publicChange).max(100),
})

export const reportReason = z.enum([
  'not_a_recipe',
  'copied',
  'private_details',
  'hateful_or_sexual',
  'dangerous',
  'other',
])

export const handle = z
  .string()
  .trim()
  .toLowerCase()
  .regex(/^[a-z0-9_]{3,20}$/)
