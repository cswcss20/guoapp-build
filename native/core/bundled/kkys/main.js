// KKYS （可可影視， kkys20.com) module for Hopeapp.
// MacCMS-style HTML scraping (api.php provide API is 403-disabled).
// Playback: the play page embeds `playSource = { src: "<signed m3u8>",
// type: "application/x-mpegURL" }` in an inline script; the site signs
// the URL server-side per page load (sign + timestamp query), so
// resolveMedia just extracts it at play time — no key material here.
// kkys24.com fronts datacenter IPs with a "cdndefend" JS PoW challenge
// (HTTP 850); kkys20.com serves plain HTML. If a challenge page is ever
// returned, fetchHtml throws CF_CHALLENGE so the app's browserFetch
// self-heal can offer in-app verification.
var SITE = "https://www.kkys20.com";
var COVER_HOST = "https://vres.jzxjlj.com";
var USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36";

var CATEGORIES = [
  { id: "1", name: "電影" },
  { id: "2", name: "連續劇" },
  { id: "3", name: "動漫" },
  { id: "4", name: "綜藝紀錄" },
  { id: "6", name: "短劇" }
];

// Site-wide source id for the APP-only 4K line: its web play page shows
// "当前线路仅供APP端观看" and carries no usable playSource, so it is
// deprioritised when picking chapters / fallbacks.
var APP_ONLY_SID = "35";

function decodeHtml(text) {
  if (!text) {
    return "";
  }
  var value = String(text);
  value = value.replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">");
  value = value.replace(/&quot;/g, "\"").replace(/&#39;/g, "'").replace(/&#43;/g, "+");
  value = value.replace(/&nbsp;/g, " ");
  return value.trim();
}

function stripTags(text) {
  return decodeHtml(String(text || "").replace(/<[^>]+>/g, " ")).replace(/\s+/g, " ").trim();
}

function isChallenge(status, body) {
  if (status === 850) {
    return true;
  }
  var head = String(body || "").slice(0, 16384);
  return head.indexOf("cdndefend") >= 0 || head.indexOf("Protected by cdndefend") >= 0;
}

function fetchHtml(url, referer) {
  var res = host.fetch({
    url: url,
    headers: { Referer: referer || SITE + "/", "User-Agent": USER_AGENT },
    timeoutMs: 25000,
    limit: 6 * 1024 * 1024,
    acceptStatus: [400, 403, 404, 500, 850]
  });
  var body = String(res.body || "");
  if (isChallenge(res.status, body)) {
    throw new Error("KKYS CF_CHALLENGE：站點要求人机验证，請完成人机验证後重試");
  }
  return body;
}

function extract(pattern, text, index) {
  var match = new RegExp(pattern).exec(text);
  return match ? decodeHtml(match[index || 1]) : "";
}

function validCategory(category) {
  for (var i = 0; i < CATEGORIES.length; i++) {
    if (CATEGORIES[i].id === String(category)) {
      return true;
    }
  }
  return false;
}

function categoryName(category) {
  for (var i = 0; i < CATEGORIES.length; i++) {
    if (CATEGORIES[i].id === String(category)) {
      return CATEGORIES[i].name;
    }
  }
  return "";
}

function categories() {
  return CATEGORIES.slice();
}

function absCover(raw) {
  var value = decodeHtml(raw || "");
  if (!value) {
    return "";
  }
  if (/^https?:\/\//.test(value)) {
    return value;
  }
  if (value.charAt(0) === "/") {
    return COVER_HOST + value;
  }
  return value;
}

// List/search cards: <a class="v-item" href="/detail/{id}.html"> with a
// lazyload cover (real cover is the /vod1/... data-original, the other
// img is a placeholder), visible .v-item-title (hidden decoys carry
// display:none), remark in .v-item-bottom.
function cardsFromHtml(html, category) {
  var items = [];
  var seen = {};
  var pattern = /<a href="\/detail\/(\d+)\.html" class="v-item">([\s\S]*?)<\/a>/g;
  var match;
  while ((match = pattern.exec(html)) !== null) {
    var sourceId = match[1];
    if (seen[sourceId]) {
      continue;
    }
    seen[sourceId] = true;
    var inner = match[2];
    var cover = "";
    var imgPattern = /data-original="([^"]+)"/g;
    var imgMatch;
    while ((imgMatch = imgPattern.exec(inner)) !== null) {
      if (imgMatch[1].indexOf("/vod1/") >= 0) {
        cover = absCover(imgMatch[1]);
        break;
      }
    }
    var title = "";
    var titlePattern = /<div class="v-item-title"([^>]*)>([^<]+)<\/div>/g;
    var titleMatch;
    while ((titleMatch = titlePattern.exec(inner)) !== null) {
      if (titleMatch[1].indexOf("display: none") >= 0 || titleMatch[1].indexOf("display:none") >= 0) {
        continue;
      }
      title = decodeHtml(titleMatch[2]);
      break;
    }
    if (!title) {
      continue;
    }
    var remark = extract("<div class=\"v-item-bottom\">[\\s\\S]{0,200}?<span>\\s*([^<]+?)\\s*</span>", inner);
    items.push({
      id: host.dramaId(sourceId),
      source: host.source,
      sourceId: sourceId,
      title: title,
      name: title,
      cover: cover,
      remark: remark,
      categoryName: categoryName(category)
    });
  }
  // Search results use a different card: a.search-result-item with the
  // title in the cover img's alt attribute.
  var searchPattern = /<a href="\/detail\/(\d+)\.html" class="search-result-item">([\s\S]*?)<\/a>/g;
  while ((match = searchPattern.exec(html)) !== null) {
    var sId = match[1];
    if (seen[sId]) {
      continue;
    }
    seen[sId] = true;
    var sInner = match[2];
    var sTitle = extract("<img[^>]*alt=\"([^\"]+)\"", sInner);
    if (!sTitle) {
      continue;
    }
    var sCover = "";
    var sImgPattern = /data-original="([^"]+)"/g;
    var sImgMatch;
    while ((sImgMatch = sImgPattern.exec(sInner)) !== null) {
      if (sImgMatch[1].indexOf("/vod1/") >= 0) {
        sCover = absCover(sImgMatch[1]);
        break;
      }
    }
    var sRemark = extract("search-result-item-header\">\\s*<div>([^<]+)</div>", sInner);
    items.push({
      id: host.dramaId(sId),
      source: host.source,
      sourceId: sId,
      title: sTitle,
      name: sTitle,
      cover: sCover,
      remark: sRemark,
      categoryName: categoryName(category)
    });
  }
  return items;
}

function filterPick(filters, id) {
  if (!filters) {
    return "";
  }
  var value = filters[id];
  if (value === undefined || value === null) {
    return "";
  }
  return String(value).trim();
}

// /show/{tid}-{type}-{area}-{lang}-{year}-{sort}-{page}.html
function showUrl(category, page, filters) {
  var segments = [
    String(category),
    filterPick(filters, "type"),
    filterPick(filters, "area"),
    filterPick(filters, "lang"),
    filterPick(filters, "year"),
    filterPick(filters, "sort"),
    String(page)
  ];
  var encoded = segments.map(function (segment) {
    return segment ? encodeURIComponent(segment) : "";
  });
  return SITE + "/show/" + encoded.join("-") + ".html";
}

function filters(category) {
  var groups = [
    {
      id: "sort",
      name: "排序",
      options: [
        { id: "", name: "預設" },
        { id: "1", name: "綜合" },
        { id: "2", name: "最新" },
        { id: "3", name: "最熱" },
        { id: "4", name: "評分" }
      ]
    }
  ];
  if (!validCategory(category)) {
    return groups;
  }
  var html = "";
  try {
    html = fetchHtml(showUrl(category, 1, null));
  } catch (error) {
    return groups;
  }
  if (!html) {
    return groups;
  }
  var rowPattern = /<strong>([^：:<]+)[:：]<\/strong>([\s\S]*?)<\/div>\s*<\/div>/g;
  var rowMatch;
  while ((rowMatch = rowPattern.exec(html)) !== null) {
    var label = stripTags(rowMatch[1]);
    var body = rowMatch[2];
    var groupId = "";
    var segmentIndex = -1;
    if (label === "類型" || label === "类型") {
      groupId = "type";
      segmentIndex = 1;
    } else if (label === "地區" || label === "地区") {
      groupId = "area";
      segmentIndex = 2;
    } else if (label === "語言" || label === "语言") {
      groupId = "lang";
      segmentIndex = 3;
    } else if (label === "年份") {
      groupId = "year";
      segmentIndex = 4;
    } else {
      continue;
    }
    var options = [{ id: "", name: "全部" }];
    var seen = { "": true };
    var linkPattern = /<a href="\/show\/([^"]+)\.html"[^>]*>([^<]+)<\/a>/g;
    var linkMatch;
    while ((linkMatch = linkPattern.exec(body)) !== null) {
      var segments = linkMatch[1].split("-");
      var value = "";
      try {
        value = decodeURIComponent(segments[segmentIndex] || "");
      } catch (error) {
        value = segments[segmentIndex] || "";
      }
      var name = decodeHtml(linkMatch[2]);
      if (!value || seen[value] || name === "全部") {
        continue;
      }
      seen[value] = true;
      options.push({ id: value, name: name });
    }
    if (options.length > 1) {
      groups.push({ id: groupId, name: label, options: options });
    }
  }
  return groups;
}

function catalogPage(page, category, filters) {
  if (!validCategory(category)) {
    throw new Error("KKYS 没有分类 " + category);
  }
  var current = page > 0 ? page : 1;
  var html = fetchHtml(showUrl(category, current, filters));
  var items = cardsFromHtml(html, category);
  var hasMore = items.length > 0 && html.indexOf("下一页") >= 0;
  return { items: items, hasMore: hasMore };
}

// Search needs the rotating `t` token that the site embeds in its own
// search links (hot-search anchors on every page). Scrape + cache it.
function searchToken() {
  try {
    var cached = host.cacheGet("kkys:search-t");
    if (typeof cached === "string" && cached) {
      return cached;
    }
  } catch (error) {}
  var html = fetchHtml(SITE + "/");
  var match = /\/search\?k=[^"]*?t=([^"&]+)/.exec(html);
  var token = match ? match[1] : "";
  if (token) {
    try {
      host.cacheSet("kkys:search-t", token, 5 * 60 * 1000);
    } catch (error) {}
  }
  return token;
}

function search(page, query, filters) {
  var keyword = String(query || "").trim();
  if (!keyword) {
    return { items: [], hasMore: false };
  }
  var current = page > 0 ? page : 1;
  var token = searchToken();
  var url = SITE + "/search?k=" + encodeURIComponent(keyword);
  if (current > 1) {
    url += "&page=" + current;
  }
  if (token) {
    url += "&t=" + token;
  }
  var html = fetchHtml(url);
  var items = cardsFromHtml(html, "");
  var hasMore = items.length > 0 && html.indexOf("page-item-next") >= 0;
  return { items: items, hasMore: hasMore };
}

// Detail page sources: source-item labels in order, one .episode-list
// block per source in the same order; each block's links share one sid.
function sourceBlocks(html) {
  var labels = [];
  var labelPattern = /source-item-label">([^<]+)<\/span>/g;
  var labelMatch;
  while ((labelMatch = labelPattern.exec(html)) !== null) {
    labels.push(decodeHtml(labelMatch[1]));
  }
  var blocks = [];
  var parts = html.split("class=\"episode-list\"");
  for (var i = 1; i < parts.length; i++) {
    var links = [];
    var linkPattern = /<a[^>]*href="\/play\/(\d+)-(\d+)-(\d+)\.html"[^>]*class="episode-item"[^>]*>\s*<span>([^<]+)<\/span>/g;
    var linkMatch;
    while ((linkMatch = linkPattern.exec(parts[i])) !== null) {
      links.push({
        detailId: linkMatch[1],
        sid: linkMatch[2],
        nid: linkMatch[3],
        label: decodeHtml(linkMatch[4])
      });
    }
    if (!links.length) {
      // Fallback: any play link in the block (markup drift).
      var anyPattern = /href="\/play\/(\d+)-(\d+)-(\d+)\.html"/g;
      var anyMatch;
      while ((anyMatch = anyPattern.exec(parts[i])) !== null) {
        links.push({ detailId: anyMatch[1], sid: anyMatch[2], nid: anyMatch[3], label: "" });
      }
    }
    if (links.length) {
      blocks.push({ name: labels[blocks.length] || ("線路" + (blocks.length + 1)), links: links });
    }
  }
  return blocks;
}

// Extract an episode number from a site label, or null. Resolution
// tokens (1080P etc.) are not episode numbers.
function episodeNumberOf(label) {
  var text = String(label || "").trim();
  if (!text) {
    return null;
  }
  var match = /第\s*(\d+)\s*[集話话期回]/.exec(text);
  if (match) {
    return parseInt(match[1], 10);
  }
  match = /(?:EP|E)\s*(\d+)/i.exec(text);
  if (match) {
    return parseInt(match[1], 10);
  }
  if (/^\d+$/.test(text)) {
    return parseInt(text, 10);
  }
  match = /(\d+)/.exec(text);
  if (match) {
    var value = parseInt(match[1], 10);
    if ([480, 720, 1080, 1440, 2160].indexOf(value) < 0) {
      return value;
    }
  }
  return null;
}

function metaField(html, label) {
  var pattern = new RegExp("detail-info-row-side\">" + label + "[:：]</div>\\s*<div class=\"detail-info-row-main\">([\\s\\S]*?)</div>");
  var match = pattern.exec(html);
  return match ? stripTags(match[1]) : "";
}

function detail(sourceId) {
  var html = fetchHtml(SITE + "/detail/" + sourceId + ".html");
  if (!html || html.indexOf("episode-list") < 0) {
    throw new Error("KKYS 没有找到这一部影片");
  }
  var title = extract("<title>([^<]+)</title>", html);
  title = title.replace(/[-－].*$/, "").trim() || sourceId;
  var cover = "";
  var coverPattern = /data-original="([^"]*\/vod1\/[^"]+)"/g;
  var coverMatch = coverPattern.exec(html);
  if (coverMatch) {
    cover = absCover(coverMatch[1]);
  }
  var desc = stripTags(extract("<div class=\"detail-desc\">([\\s\\S]*?)</div>", html));
  var typeText = metaField(html, "類型") || metaField(html, "类型");
  var yearText = metaField(html, "年份");
  var actorsText = metaField(html, "演員") || metaField(html, "演员");
  var directorText = metaField(html, "導演") || metaField(html, "导演");
  var tags = [];
  if (typeText) {
    var parts = typeText.split(/[,，、\s]+/);
    for (var i = 0; i < parts.length; i++) {
      var tag = parts[i].trim();
      if (tag && tags.indexOf(tag) < 0) {
        tags.push(tag);
      }
    }
  }
  var intro = desc;
  var castLines = [];
  if (actorsText) {
    castLines.push("主演：" + actorsText);
  }
  if (directorText) {
    castLines.push("导演：" + directorText);
  }
  if (castLines.length && intro) {
    intro = castLines.join("\n") + "\n\n" + intro;
  } else if (castLines.length) {
    intro = castLines.join("\n");
  }
  var drama = {
    id: host.dramaId(sourceId),
    source: host.source,
    sourceId: sourceId,
    title: title,
    name: title,
    intro: intro,
    cover: cover,
    tags: tags,
    categoryName: tags.length ? tags[0] : "",
    onlineDate: (/^\d{4}/.exec(yearText) || [""])[0],
    totalEpisode: 0
  };
  // 主演陣容（detail 合約可選欄 cast）：詳情頁「演員」列純文字名單
  // （站方以「 / 」分隔，名字是搜尋連結，無頭像／角色），拆名入 cast。
  var cast = [];
  if (actorsText) {
    var actorNames = actorsText.split(/[,，、\/]+/);
    for (var a = 0; a < actorNames.length && cast.length < 30; a++) {
      var actorName = actorNames[a].trim();
      if (actorName) {
        cast.push({ name: actorName });
      }
    }
  }
  if (cast.length > 0) {
    drama.cast = cast;
  }
  var blocks = sourceBlocks(html);
  var best = null;
  for (var b = 0; b < blocks.length; b++) {
    if (blocks[b].links[0].sid === APP_ONLY_SID) {
      continue;
    }
    if (!best || blocks[b].links.length > best.links.length) {
      best = blocks[b];
    }
  }
  if (!best && blocks.length) {
    best = blocks[0];
  }
  if (!best) {
    throw new Error("KKYS 这一部影片暂无可播放的线路");
  }
  var chapters = [];
  for (var c = 0; c < best.links.length; c++) {
    var link = best.links[c];
    var rawLabel = String(link.label || "").trim();
    var extracted = episodeNumberOf(rawLabel);
    var number = extracted !== null ? extracted : (c + 1);
    // Display titles are plain episode numbers only (user convention
    // 2026-12-03): 第01集 -> "1"; a single-item title （正片 / 1080P
    // movie) -> "1". No extractable number in a multi-episode list
    // falls back to the trimmed site text. Ids/URLs are untouched.
    var episodeTitle;
    if (best.links.length === 1) {
      episodeTitle = "1";
    } else if (extracted !== null) {
      episodeTitle = String(extracted);
    } else if (rawLabel) {
      episodeTitle = rawLabel;
    } else {
      episodeTitle = String(number);
    }
    chapters.push({
      id: host.chapterId(sourceId, link.sid + "-" + link.nid),
      source: host.source,
      title: episodeTitle,
      currentEpisode: number,
      pageUrl: SITE + "/play/" + link.detailId + "-" + link.sid + "-" + link.nid + ".html",
      referer: SITE + "/",
      vip: false
    });
  }
  drama.totalEpisode = chapters.length;
  return { drama: drama, chapters: chapters };
}

function chapterKey(chapter) {
  var id = chapter && chapter.id ? String(chapter.id) : "";
  var pos = id.lastIndexOf(":");
  return pos >= 0 ? id.slice(pos + 1) : id;
}

// Extract playSource.src from a play page. Tolerates quote style,
// field order and \/ escaping; returns "" when absent (e.g. the
// APP-only line's web page).
function extractPlaySource(html) {
  var match = /playSource\s*=\s*\{[\s\S]{0,400}?src\s*:\s*["']([^"']+)["']/.exec(html);
  if (!match) {
    match = /src\s*:\s*["'](https?:[^"']+\.m3u8[^"']*)["']/.exec(html);
  }
  if (!match) {
    return "";
  }
  var url = match[1].replace(/\\\//g, "/");
  try {
    url = decodeURIComponent(url);
  } catch (error) {}
  return decodeHtml(url);
}

function resolvePlayUrl(playUrl) {
  var html = fetchHtml(playUrl);
  var url = extractPlaySource(html);
  if (!/^https?:\/\//.test(url)) {
    throw new Error("KKYS 播放页没有返回播放地址");
  }
  return { url: url, referer: playUrl };
}

// Same quality parsing as ikanbot's lineQuality: explicit resolution
// tokens only (plus 4K), everything else 0.
function lineQuality(name) {
  var text = String(name || "");
  if (/4\s?K/i.test(text)) {
    return 2160;
  }
  var matched = /(2160|1440|1080|720|480)/.exec(text);
  if (!matched) {
    return 0;
  }
  var value = Number(matched[1]);
  return value >= 480 && value <= 2160 ? value : 0;
}

// Soft budget for resolving extra lines: the host gives resolveMedia
// 60s, and each line costs one play-page fetch. The chapter's own line
// is always resolved first, so hitting the budget only trims the tail
// of the picker.
var RESOLVE_BUDGET_MS = 40000;

function resolveMedia(task) {
  var chapter = (task && task.chapter) || {};
  var playUrl = chapter.pageUrl || "";
  var key = chapterKey(chapter);
  if (!playUrl && key) {
    var idParts = String(chapter.id || "").split(":");
    if (idParts.length >= 3) {
      playUrl = SITE + "/play/" + idParts[1] + "-" + key + ".html";
    }
  }
  if (!playUrl) {
    throw new Error("KKYS 这一集缺少播放页地址");
  }
  var startedAt = Date.now();
  var playMatch = /\/play\/(\d+)-(\d+)-(\d+)\.html/.exec(playUrl);

  // ikanbot-style selectable lines: enumerate every source block on the
  // detail page, resolve the same episode (by index; nids are
  // per-source) on each, and return them as media.variants so the
  // player offers a line picker.
  var blocks = [];
  var epIndex = -1;
  var ownBlock = -1;
  if (playMatch) {
    try {
      blocks = sourceBlocks(fetchHtml(SITE + "/detail/" + playMatch[1] + ".html"));
    } catch (error) {
      blocks = [];
    }
    for (var b = 0; b < blocks.length; b++) {
      for (var i = 0; i < blocks[b].links.length; i++) {
        if (blocks[b].links[i].sid === playMatch[2] && blocks[b].links[i].nid === playMatch[3]) {
          epIndex = i;
          ownBlock = b;
          break;
        }
      }
      if (epIndex >= 0) {
        break;
      }
    }
  }

  var options = [];
  var seen = {};
  var lastError = null;
  function addOption(block, link) {
    var url = SITE + "/play/" + link.detailId + "-" + link.sid + "-" + link.nid + ".html";
    try {
      var resolved = resolvePlayUrl(url);
      if (seen[resolved.url]) {
        return;
      }
      seen[resolved.url] = true;
      options.push({
        url: resolved.url,
        referer: resolved.referer,
        quality: lineQuality(block.name),
        label: block.name
      });
    } catch (error) {
      lastError = error;
    }
  }

  if (epIndex >= 0) {
    // Own source first (the line detail() picked), then the rest by
    // episode count. The APP-only line goes last; its web play page
    // has no playSource, so it fails to resolve and drops out of the
    // picker gracefully.
    var rest = [];
    for (var b2 = 0; b2 < blocks.length; b2++) {
      if (b2 !== ownBlock) {
        rest.push(b2);
      }
    }
    rest.sort(function (x, y) {
      var ax = blocks[x].links[0].sid === APP_ONLY_SID ? 1 : 0;
      var ay = blocks[y].links[0].sid === APP_ONLY_SID ? 1 : 0;
      if (ax !== ay) {
        return ax - ay;
      }
      return blocks[y].links.length - blocks[x].links.length;
    });
    var order = [ownBlock].concat(rest);
    for (var o = 0; o < order.length; o++) {
      var link = blocks[order[o]].links[epIndex];
      if (!link) {
        continue;
      }
      if (options.length > 0 && Date.now() - startedAt > RESOLVE_BUDGET_MS) {
        break;
      }
      addOption(blocks[order[o]], link);
    }
  }

  if (options.length === 0) {
    // Detail enumeration unavailable: resolve the chapter's own play
    // page directly (pre-1.0.130 behaviour).
    try {
      var single = resolvePlayUrl(playUrl);
      options.push({ url: single.url, referer: single.referer, quality: 0, label: "" });
    } catch (error) {
      lastError = error;
    }
  }
  if (options.length === 0) {
    throw lastError || new Error("KKYS 播放页没有返回播放地址");
  }
  // Fresh root object (never hang variants off options[0] itself, or
  // media.variants[0] === media and host serialization fails).
  var primary = options[0];
  var media = { url: primary.url, referer: primary.referer, quality: primary.quality, label: primary.label };
  media.variants = options.slice();
  return media;
}

module.exports = {
  validCategory: validCategory,
  categories: categories,
  filters: filters,
  catalogPage: catalogPage,
  search: search,
  detail: detail,
  resolveMedia: resolveMedia
};

// —— Extended API: cover / metadata (same shapes as libvio). ——

function extStr(value) {
  return value === undefined || value === null ? "" : String(value);
}

function extIsRecord(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function extSourceIdOf(drama, id) {
  var sid = extStr(id);
  if (!sid && extIsRecord(drama)) {
    sid = extStr(drama.sourceId);
  }
  if (!sid && extIsRecord(drama)) {
    var full = extStr(drama.id);
    var prefix = host.source + ":";
    if (full.indexOf(prefix) === 0) {
      sid = full.slice(prefix.length);
    }
  }
  return sid;
}

function coverAddress(drama, id) {
  if (extIsRecord(drama) && extStr(drama.cover)) {
    return extStr(drama.cover);
  }
  var sid = extSourceIdOf(drama, id);
  if (!/^\d+$/.test(sid)) {
    throw new Error("KKYS 條目 ID 無效");
  }
  var html = fetchHtml(SITE + "/detail/" + sid + ".html");
  var match = /data-original="([^"]*\/vod1\/[^"]+)"/.exec(html);
  return match ? absCover(match[1]) : "";
}

function needsExtraMetadata(drama) {
  if (!extIsRecord(drama)) {
    return false;
  }
  var hasTags = Array.isArray(drama.tags) && drama.tags.length > 0;
  var desc = extStr(drama.description) || extStr(drama.intro) || extStr(drama.desc);
  return !hasTags || !desc;
}

function extraMetadata(drama, id) {
  try {
    var sid = extSourceIdOf(drama, id);
    if (!/^\d+$/.test(sid)) {
      return null;
    }
    var d = detail(sid).drama;
    var patch = { id: host.dramaId(sid), sourceId: sid, source: host.source };
    if (d.title) {
      patch.title = d.title;
      patch.name = d.title;
    }
    if (d.intro) {
      patch.desc = d.intro;
      patch.intro = d.intro;
    }
    if (d.cover) {
      patch.cover = d.cover;
      patch.coverUrl = d.cover;
    }
    if (Array.isArray(d.tags) && d.tags.length > 0) {
      patch.tags = d.tags.slice(0, 24);
    }
    if (d.categoryName) {
      patch.categoryName = d.categoryName;
    }
    if (d.onlineDate) {
      patch.onlineDate = d.onlineDate;
    }
    if (d.totalEpisode) {
      patch.totalEpisode = d.totalEpisode;
    }
    return patch;
  } catch (error) {
    return null;
  }
}

module.exports.coverAddress = coverAddress;
module.exports.needsExtraMetadata = needsExtraMetadata;
module.exports.extraMetadata = extraMetadata;
