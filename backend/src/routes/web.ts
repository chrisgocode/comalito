import { type Context, Hono } from 'hono'
import { html } from 'hono/html'
import { secureHeaders } from 'hono/secure-headers'
import type { AppEnv } from '../env'
import { notFound } from '../lib/errors'
import { type RecipeContent, uuid } from '../lib/schemas'
import { findInvitation } from './household'
import { findPublic, toPublicRecipe } from './publishing'

/** Pages for people who follow a link without the app, and the ones the App Store asks for. */
export const webRoutes = new Hono<AppEnv>()

const pageHeaders = secureHeaders({
  contentSecurityPolicy: {
    defaultSrc: ["'none'"],
    styleSrc: ["'unsafe-inline'"],
    imgSrc: ["'self'"],
    baseUri: ["'none'"],
    formAction: ["'none'"],
    frameAncestors: ["'none'"],
  },
})

webRoutes.get('/.well-known/apple-app-site-association', (c) =>
  c.json({
    applinks: {
      details: [
        {
          appIDs: [`${c.env.APPLE_TEAM_ID}.${c.env.APPLE_BUNDLE_ID}`],
          components: [{ '/': '/r/*' }, { '/': '/h/*' }],
        },
      ],
    },
  }),
)

const page = (
  title: string,
  content: ReturnType<typeof html>,
  head: ReturnType<typeof html> | '' = '',
) => html`<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <title>${title}</title>
    ${head}
    <style>
      :root { color-scheme: light dark; --ground: #f3f5f2; --ink: #151817; --secondary: #535c59; --plate: #eef1ef; }
      @media (prefers-color-scheme: dark) {
        :root { --ground: #2b2c2a; --ink: #f2f4f0; --secondary: #b7bdb6; }
      }
      body { margin: 0; background: var(--ground); color: var(--ink); font: 17px/1.45 -apple-system, system-ui, sans-serif; overflow-wrap: anywhere; }
      main { max-width: 34rem; margin: 0 auto; padding: 2rem 1.25rem 4rem; }
      h1 { font-size: clamp(2rem, 9vw, 3rem); font-stretch: 150%; line-height: 1.05; letter-spacing: -0.03em; margin: 0 0 .5rem; text-wrap: balance; }
      h2 { font-size: 1.3rem; margin: 2.25rem 0 .75rem; }
      p { margin: 0 0 1rem; }
      .by { color: var(--secondary); }
      .photo { display: block; width: min(70vw, 20rem); aspect-ratio: 1; object-fit: cover; border-radius: 50%; margin: 0 0 1.75rem; }
      dl { display: grid; grid-template-columns: minmax(5rem, auto) 1fr; gap: .6rem 1rem; margin: 0; }
      dt { font-weight: 600; }
      dd { margin: 0; }
      ol { margin: 0; padding-left: 1.4rem; }
      li { margin-bottom: .85rem; padding-left: .3rem; }
      .notes { white-space: pre-line; }
      a { color: inherit; }
    </style>
  </head>
  <body>
    <main>${content}</main>
  </body>
</html>`

webRoutes.get('/r/:id', pageHeaders, async (c) => {
  const id = uuid.safeParse(c.req.param('id'))
  const row = id.success ? await findPublic(c, id.data) : null
  if (!row) {
    return c.html(
      page(
        'Recipe not found',
        html`<h1>This recipe isn’t public</h1>
          <p>Whoever shared it may have made it private again.</p>`,
      ),
      404,
    )
  }
  const recipe = toPublicRecipe(row)
  const content = recipe.content as RecipeContent
  const photo = recipe.photoId && `/r/${recipe.recipeId}/photo`
  // Unpublishing has to work at once, so nothing may keep a copy.
  c.header('cache-control', 'no-store')
  return c.html(
    page(
      `${content.title}, by ${recipe.author.name}`,
      html`
        ${photo ? html`<img class="photo" src="${photo}" alt="" />` : ''}
        <h1>${content.title}</h1>
        <p class="by">
          By ${recipe.author.name}${content.from ? `, from ${content.from}` : ''}${
            content.servings ? `. Serves ${content.servings}` : ''
          }
        </p>
        <h2>Ingredients</h2>
        <dl>
          ${content.ingredients.map((item) => html`<dt>${item.amount}</dt><dd>${item.name}</dd>`)}
        </dl>
        <h2>Steps</h2>
        <ol>
          ${content.steps.map((step) => html`<li>${step.text}</li>`)}
        </ol>
        ${content.notes ? html`<h2>Notes</h2><p class="notes">${content.notes}</p>` : ''}
      `,
      html`<meta name="robots" content="noindex" />
        <meta property="og:title" content="${content.title}" />
        <meta property="og:description" content="A recipe by ${recipe.author.name}" />
        ${
          photo
            ? html`<meta property="og:image" content="${new URL(photo, c.req.url).href}" />`
            : ''
        }`,
    ),
  )
})

webRoutes.get('/r/:id/photo', async (c) => {
  const id = uuid.safeParse(c.req.param('id'))
  if (!id.success) throw notFound()
  // The API route holds the visibility rules; this is the same photo under a shorter address.
  const { app } = await import('../app')
  return app.fetch(
    new Request(new URL(`/v1/public/${id.data}/photo/large`, c.req.url), {
      headers: { 'if-none-match': c.req.header('if-none-match') ?? '' },
    }),
    c.env,
    c.executionCtx,
  )
})

/** An invitation, for somebody without the app. It says no more than the person who sent it already did. */
webRoutes.get('/h/:token', pageHeaders, async (c) => {
  const invitation = await findInvitation(c.env.DB, c.req.param('token'))
  c.header('cache-control', 'no-store')
  const head = html`<meta name="robots" content="noindex" />`
  if (!invitation) {
    return c.html(
      page(
        'Invitation closed',
        html`<h1>This invitation no longer works</h1>
          <p>Each one lets in one person, and lasts 7 days. Ask for a new one.</p>`,
        head,
      ),
      404,
    )
  }
  const from = invitation.invitedBy ?? 'Someone'
  return c.html(
    page(
      `${from} invites you to ${invitation.household}`,
      html`<h1>${from} invites you to ${invitation.household}</h1>
        <p>In Comal, the people you eat with share the week, the groceries and a cookbook.</p>
        <p>Get Comal on your iPhone, then open this link again.</p>`,
      html`${head}<meta property="og:title" content="${from} invites you to ${invitation.household}" />
        <meta property="og:description" content="One week, one grocery list and one cookbook, in Comal" />`,
    ),
  )
})

const contact = (c: Context<AppEnv>) =>
  c.env.SUPPORT_EMAIL
    ? html`<p>Write to <a href="mailto:${c.env.SUPPORT_EMAIL}">${c.env.SUPPORT_EMAIL}</a>.</p>`
    : ''

webRoutes.get('/support', pageHeaders, (c) =>
  c.html(
    page(
      'Comal support',
      html`<h1>Support</h1>
        <p>Something wrong, or a recipe that shouldn’t be public? You can report a recipe, a meal, a reply or a person in the app.</p>
        ${contact(c)}
        <h2>Delete your account</h2>
        <p>In the app, open Recipes, tap the person at the top, then Settings, then Delete account. Recipes on your iPhone stay there.</p>`,
    ),
  ),
)

webRoutes.get('/privacy', pageHeaders, (c) =>
  c.html(
    page(
      'Comal privacy',
      html`<h1>Privacy</h1>
        <p>You can use Comal without an account. Then your recipes, meals, photos and recordings stay on your iPhone and in its backup.</p>
        <h2>Recordings, photos and pages</h2>
        <p>Your recordings never leave your iPhone. The phone turns them into text. If you let Comal’s server write your recipes, only that text is sent. A language model (Gemma) running at Cloudflare turns it into a recipe, and we don’t store the text. If you don’t, your iPhone writes the recipe itself and nothing is sent. You can change this in Settings at any time.</p>
        <p>It is the same for a recipe you save from a photo, a video or a web page: your iPhone opens the page and reads the words itself. Only the words are sent, and only if you let Comal’s server write your recipes. If a page says its recipe is on another website or in the cook’s profile, your iPhone looks there too. If the recipe is only told in the page’s video, your iPhone watches it and then deletes it. Those websites see a visit from your iPhone, as in any browser.</p>
        <p>We never see your photos or a whole video. But some videos don’t tell their recipe at all. Then Comal asks whether its server may work it out from pictures. If you agree, up to 32 small pictures from the video are sent with its words, the same language model looks at them, and we don’t store them. After that Comal does the same for other videos without a recipe, until you change it in Settings.</p>
        <h2>If you sign in</h2>
        <p>We store an ID from Apple, the name and handle you choose, your recipes and their earlier versions, your meals and photos, the meals you plan and your groceries, who you follow or block, and what you like and reply. Only you can see your meals, plans and groceries, unless you share a kitchen or choose to show a meal to others. This is so your recipes can be on all your devices.</p>
        <h2>If you share a kitchen</h2>
        <p>The people in your household see your planned meals and groceries, the recipes you put in the cookbook and who changed them, and what you are called at home. They also see the photo, the day and what you wrote under meals you show them, and those you cook from that cookbook unless you switch that off. They never see your other recipes, your stars, your meal notes or your recordings. When you leave, everyone keeps their own copy of the cookbook, and nobody sees your meals any more.</p>
        <h2>What you publish</h2>
        <p>Anyone can see a recipe you publish, with your name and handle. It is checked automatically first. You can make it private again at any time. People who already made it theirs keep their copy.</p>
        <h2>Meals, likes and replies</h2>
        <p>For each meal you choose who sees it: only you, your household, or people who follow you. Anyone with an account can follow you, and you can see who does and block them. Others get the photo, the dish, the time and what you wrote for them, never your stars or notes. Before followers see it, and before anyone outside your household can read a reply, it is checked automatically. Your name is shown on your likes and replies.</p>
        <h2>Who handles it</h2>
        <p>Cloudflare stores the data and runs the automatic check for us. There are no ads, no trackers, and nothing is sold.</p>
        <h2>Deleting it</h2>
        <p>Delete a recipe or meal and we erase it 30 days later. Delete your account and your data is erased from our servers, usually within an hour. What you put in a household’s cookbook stays with that household, without your name. Database backups last up to 30 more days.</p>
        ${contact(c)}`,
    ),
  ),
)
