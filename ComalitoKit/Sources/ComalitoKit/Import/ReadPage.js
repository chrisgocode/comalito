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
    const find = (value) => {
      if (!value || typeof value !== "object") return undefined;
      if (value.id === id && typeof value.desc === "string") return value;
      for (const part of Object.values(value)) {
        const found = find(part);
        if (found) return found;
      }
      return undefined;
    };
    try {
      return find(JSON.parse(data.textContent));
    } catch {
      return undefined;
    }
  };
  // The reel on an Instagram page. Its description is there for anyone, and so is the file that the page plays.
  const instagram = () => {
    const code = (location.pathname.match(/\/(?:reels?|p|tv)\/([\w-]+)/) || [])[1];
    if (!code || !/(^|\.)instagram\.com$/.test(location.hostname)) return undefined;
    const find = (value) => {
      if (!value || typeof value !== "object") return undefined;
      if (value.code === code && (value.video_versions || value.caption)) return value;
      for (const part of Object.values(value)) {
        const found = find(part);
        if (found) return found;
      }
      return undefined;
    };
    for (const element of all('script[type="application/json"]')) {
      if (!element.textContent.includes(code)) continue;
      try {
        const found = find(JSON.parse(element.textContent));
        if (found) return found;
      } catch {}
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
  let spoken = "";
  try {
    spoken = await subtitles();
  } catch {}

  const main = document.querySelector("article, main, [role=main]") || document.body;
  return {
    url: location.href,
    title: meta("og:title") || document.title || "",
    site: meta("og:site_name"),
    caption: (caption || "").slice(0, 20000),
    spoken,
    video: file(reel) || null,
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

// Safari looks for this name.
var ExtensionPreprocessingJS = {
  run: (parameters) => readPage().then((page) => parameters.completionFunction(page)),
};
