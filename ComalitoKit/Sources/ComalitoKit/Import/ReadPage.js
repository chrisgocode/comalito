// Everything inside some JSON that passes a test, wherever it is.
function* inside(value, test) {
  if (!value || typeof value !== "object") return;
  if (test(value)) yield value;
  for (const part of Object.values(value)) yield* inside(part, test);
}

function* embedded() {
  for (const element of document.querySelectorAll('script[type="application/json"]')) {
    try {
      yield JSON.parse(element.textContent);
    } catch {}
  }
}

// Collects what a page says about a recipe. Runs in the app's own page loader, and in Safari when someone shares a page.
async function readPage() {
  const all = (selector) => Array.from(document.querySelectorAll(selector));
  const text = (element) => (element.innerText || element.textContent || element.content || "").trim();
  const meta = (name) => {
    const element = document.querySelector(`meta[property="${name}"], meta[name="${name}"]`);
    return element ? element.content || "" : "";
  };

  // The video on a TikTok page: what was written under it, and its subtitles.
  const tiktok = () => {
    const id = (location.pathname.match(/\/(?:video|photo|v)\/(\d+)/) || [])[1];
    const data = document.getElementById("__UNIVERSAL_DATA_FOR_REHYDRATION__") || document.getElementById("SIGI_STATE");
    if (!id || !data) return undefined;
    try {
      return inside(JSON.parse(data.textContent), (value) => value.id === id && typeof value.desc === "string").next().value;
    } catch {
      return undefined;
    }
  };
  // The reel on an Instagram page. Its description is there for anyone, and so is the file that the page plays.
  const instagram = () => {
    const code = (location.pathname.match(/\/(?:reels?|p|tv)\/([\w-]+)/) || [])[1];
    if (!code || !/(^|\.)instagram\.com$/.test(location.hostname)) return undefined;
    for (const json of embedded()) {
      const found = inside(json, (value) => value.code === code && (value.video_versions || value.caption)).next().value;
      if (found) return found;
    }
    return undefined;
  };
  // Large enough to read what is on screen, and no larger.
  const file = (reel) => {
    const sizes = ((reel && reel.video_versions) || []).filter((size) => size.url);
    const enough = sizes.filter((size) => size.width >= 540).sort((one, two) => one.width - two.width);
    return (enough[0] || sizes[0] || {}).url;
  };

  const video = tiktok();
  const reel = instagram();
  const youtube = window.ytInitialPlayerResponse;
  const details = youtube && youtube.videoDetails;
  const caption =
    (video && video.desc) ||
    (reel && reel.caption && reel.caption.text) || (details && `${details.title}\n${details.shortDescription}`);

  // Turns the subtitles on, as anyone can, and waits for them. The video doesn't play. Safari can't listen in on that,
  // so there the app opens the page once more.
  const youtubeSubtitles = async () => {
    const list = youtube.captions && youtube.captions.playerCaptionsTracklistRenderer;
    const tracks = (list && list.captionTracks) || [];
    if (!tracks.length || window.comalSubtitles === undefined) return "";
    // Written by a person, in the language that is spoken. The others are translations.
    const heard = tracks.find((track) => track.kind === "asr");
    const written = tracks.filter((track) => track.kind !== "asr");
    const best = (heard ? written.find((track) => track.languageCode === heard.languageCode) : written[0]) || heard;
    const end = Date.now() + 10000;
    let asked = 0;
    while (!window.comalSubtitles && Date.now() < end) {
      const player = document.getElementById("movie_player");
      if (player && player.setOption && Date.now() - asked > 1500) {
        asked = Date.now();
        try {
          player.loadModule("captions");
          player.setOption("captions", "track", { languageCode: best.languageCode, kind: best.kind });
        } catch {}
      }
      await new Promise((resolve) => setTimeout(resolve, 200));
    }
    if (!window.comalSubtitles) return "";
    return (JSON.parse(window.comalSubtitles).events || [])
      .map((event) => (event.segs || []).map((part) => part.utf8).join(""))
      .join(" ")
      .replace(/\s+/g, " ")
      .trim()
      .slice(0, 20000);
  };

  // Subtitles hold what was said. Without them there is still the caption.
  const subtitles = async () => {
    if (youtube) return youtubeSubtitles();
    let address;
    if (video && video.video && Array.isArray(video.video.subtitleInfos)) {
      const all = video.video.subtitleInfos.filter((info) => info.Format === "webvtt" && info.Url);
      const best = all.find((info) => info.Source === "ASR") || all[0];
      address = best && best.Url;
    }
    if (!address) return "";
    const reply = await fetch(address, { signal: AbortSignal.timeout(6000) });
    if (!reply.ok) return "";
    return (await reply.text())
      .split("\n")
      .map((line) => line.replace(/<[^>]+>/g, "").trim())
      .filter((line) => line && !/^(WEBVTT|NOTE|STYLE|Kind:|Language:|\d+$)|-->/.test(line))
      .filter((line, index, lines) => line !== lines[index - 1])
      .join(" ")
      .slice(0, 20000);
  };
  // "Recipe in the first comment." Only what the cook wrote there, never what others did.
  const comments = async () => {
    if (reel) {
      const cook = (reel.user || reel.owner || {}).username;
      const found = [];
      for (const json of embedded()) {
        for (const list of inside(json, (value) => value.comments_connection)) {
          for (const { node } of list.comments_connection.edges || []) {
            if (cook && node && node.user && node.user.username === cook) found.push(node.text);
          }
        }
      }
      return found;
    }
    if (!details || !window.ytInitialData || !window.ytcfg) return [];
    // The first comments come from where the page itself gets them.
    const isComments = (value) => /comment/.test(value.sectionIdentifier || value.panelIdentifier || value.targetId || "");
    const hasMore = (value) => value.continuationCommand && value.continuationCommand.token;
    let next;
    for (const section of inside(window.ytInitialData, isComments)) {
      // A button that opens the comments is named after them too.
      next = inside(section, hasMore).next().value;
      if (next) break;
    }
    if (!next) return [];
    const reply = await fetch("/youtubei/v1/next?prettyPrint=false", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        context: window.ytcfg.get("INNERTUBE_CONTEXT"),
        continuation: next.continuationCommand.token,
      }),
      signal: AbortSignal.timeout(6000),
    });
    const json = await reply.json();
    // The page for computers and the one for phones say it differently.
    const large = Array.from(inside(json, (value) => value.author && value.author.isCreator && value.properties));
    const small = Array.from(inside(json, (value) => value.authorIsChannelOwner && value.contentText));
    return [
      ...large.map((comment) => (comment.properties.content || {}).content),
      ...small.map((comment) => (comment.contentText.runs || []).map((run) => run.text).join("")),
    ];
  };

  // The small pictures that YouTube shows while someone drags along a video, several on each sheet.
  const previews = () => {
    const boards = youtube && youtube.storyboards && youtube.storyboards.playerStoryboardSpecRenderer;
    const [address, ...sizes] = ((boards && boards.spec) || "").split("|");
    if (!sizes.length) return undefined;
    const [width, height, count, columns, rows, , name, signature] = sizes[sizes.length - 1].split("#");
    const sheets = Array.from({ length: Math.ceil(count / (columns * rows)) }, (_, index) =>
      `${address.replace("$L", sizes.length - 1).replace("$N", name).replace("$M", index)}&sigh=${signature}`,
    );
    return { sheets, width: +width, height: +height, count: +count, columns: +columns, rows: +rows };
  };
  const cook = (reel && (reel.user || reel.owner)) || (video && video.author);
  const profile =
    cook && (reel ? `https://www.instagram.com/${cook.username}/` : cook.uniqueId && `https://www.tiktok.com/@${cook.uniqueId}`);

  const [spoken, written] = await Promise.all([subtitles().catch(() => ""), comments().catch(() => [])]);

  const main = document.querySelector("article, main, [role=main]") || document.body;
  return {
    url: location.href,
    title: meta("og:title") || document.title || "",
    site: meta("og:site_name"),
    caption: (caption || "").slice(0, 20000),
    spoken,
    comments: written.filter(Boolean).slice(0, 5).join("\n").slice(0, 20000),
    video: file(reel) || (video && video.video && video.video.playAddr) || null,
    previews: previews() || null,
    profile: profile || null,
    // YouTube describes itself when a video has no description.
    about: details ? "" : (meta("og:description") || meta("description")).slice(0, 20000),
    data: all('script[type="application/ld+json"]')
      .map((element) => element.textContent)
      .filter((json) => json.includes("Recipe"))
      .slice(0, 10),
    ingredients: all("[itemprop=recipeIngredient], [itemprop=ingredients]").map(text).slice(0, 200),
    steps: all("[itemprop=recipeInstructions] li, [itemprop=recipeInstructions] p").map(text).slice(0, 200),
    text: main ? text(main).slice(0, 20000) : "",
  };
}

// Where a page leads to, on the same site.
function readLinks() {
  const site = location.hostname.replace(/^www\./, "");
  return Array.from(document.querySelectorAll("a[href]"))
    .filter((link) => link.hostname.replace(/^www\./, "") === site)
    .map((link) => ({ url: link.href.split("#")[0], text: (link.textContent || "").replace(/\s+/g, " ").trim() }))
    .slice(0, 600);
}

// Where the cook's profile leads to, or a page that only lists someone's links.
function readBio() {
  const found = [];
  const add = (url, text) => url && /^https?:/.test(url) && found.push({ url, text: (text || "").trim() });
  for (const json of embedded()) {
    for (const user of inside(json, (value) => Array.isArray(value.bio_links))) {
      for (const link of user.bio_links) add(link.url, link.title);
    }
    for (const user of inside(json, (value) => value.bioLink && value.bioLink.link)) add(user.bioLink.link, "");
  }
  if (!/(^|\.)(instagram|tiktok)\.com$/.test(location.hostname)) {
    for (const link of document.querySelectorAll("a[href]")) {
      if (link.hostname !== location.hostname) add(link.href, link.textContent);
    }
  }
  return found.slice(0, 100);
}

// Safari looks for this name.
var ExtensionPreprocessingJS = {
  run: (parameters) => readPage().then((page) => parameters.completionFunction(page)),
};
