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
  const video = tiktok();
  const youtube = window.ytInitialPlayerResponse;
  const caption = (video && video.desc) || (youtube && youtube.videoDetails && youtube.videoDetails.shortDescription);

  // Subtitles hold what was said. Without them there is still the caption.
  const subtitles = async () => {
    let address;
    if (video && video.video && Array.isArray(video.video.subtitleInfos)) {
      const all = video.video.subtitleInfos.filter((info) => info.Format === "webvtt" && info.Url);
      const best = all.find((info) => info.Source === "ASR") || all[0];
      address = best && best.Url;
    } else if (youtube && youtube.captions) {
      const tracks = youtube.captions.playerCaptionsTracklistRenderer.captionTracks || [];
      const best = tracks.find((track) => track.kind !== "asr") || tracks[0];
      address = best && `${best.baseUrl}&fmt=vtt`;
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
    about: (meta("og:description") || meta("description")).slice(0, 20000),
    data: all('script[type="application/ld+json"]')
      .map((element) => element.textContent)
      .filter((json) => json.includes("Recipe"))
      .slice(0, 10),
    ingredients: all("[itemprop=recipeIngredient], [itemprop=ingredients]").map(text).slice(0, 200),
    steps: all("[itemprop=recipeInstructions] li, [itemprop=recipeInstructions] p").map(text).slice(0, 200),
    text: main ? text(main).slice(0, 20000) : "",
  };
}

// Safari looks for this name.
var ExtensionPreprocessingJS = {
  run: (parameters) => readPage().then((page) => parameters.completionFunction(page)),
};
