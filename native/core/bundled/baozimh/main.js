// 包子漫画 (baozimh / webmota) module for Hopeapp — generic comic
// capability (capabilities: ["search", "comic", "suggestions"],
// manifest comic:true). Public pages only, no login. The site
// rotates domains, so every request tries the mirror list in
// order and falls back on HTTP errors, empty bodies, and the
// gatekeeper "challenge_required" response (baozimh.com mirrors
// currently challenge datacenter IPs; webmota mirrors answer).
// Lists come from the site's own AMP JSON endpoint
// /api/bzmhq/amp_comic_list (type/region/state/filter/page);
// search, detail and chapter pages are server-rendered HTML
// parsed with regexes. Chapter images live on *.bzcdn.net and
// are rewritten to static-tw.baozimh.com (same path, verified
// reachable without a referer); comicPages returns plain image
// URLs, no band descramble. resolveMedia throws: comics are
// read, not played.
var MIRRORS = [
  "https://cn.webmota.com",
  "https://www.webmota.com",
  "https://cn.baozimh.com",
  "https://www.baozimh.com"
];
var COVER_BASE = "https://static-tw.baozimh.com/cover/";
var USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
var PAGE_LIMIT = 36;
var ID_RE = /^[A-Za-z0-9_-]+$/;
var CHAPTER_KEY_RE = /^\d+_\d+$/;

// Each category fixes at most one list dimension:
//   dim "region" -> region=<value>   (cn/jp/kr/en)
//   dim "state"  -> state=<value>    (serial/pub)
//   dim "type"   -> type=<value>     (site classify types)
//   dim "all"    -> no dimension fixed
var CATEGORIES = [
  { id: "all", name: "全部漫畫", dim: "all", value: "" },
  { id: "cn", name: "國漫", dim: "region", value: "cn" },
  { id: "jp", name: "日漫", dim: "region", value: "jp" },
  { id: "kr", name: "韓漫", dim: "region", value: "kr" },
  { id: "en", name: "歐美", dim: "region", value: "en" },
  { id: "serial", name: "連載中", dim: "state", value: "serial" },
  { id: "pub", name: "已完結", dim: "state", value: "pub" },
  { id: "lianai", name: "戀愛", dim: "type", value: "lianai" },
  { id: "chunai", name: "純愛", dim: "type", value: "chunai" },
  { id: "gufeng", name: "古風", dim: "type", value: "gufeng" },
  { id: "yineng", name: "異能", dim: "type", value: "yineng" },
  { id: "xuanyi", name: "懸疑", dim: "type", value: "xuanyi" },
  { id: "juqing", name: "劇情", dim: "type", value: "juqing" },
  { id: "kehuan", name: "科幻", dim: "type", value: "kehuan" },
  { id: "qihuan", name: "奇幻", dim: "type", value: "qihuan" },
  { id: "xuanhuan", name: "玄幻", dim: "type", value: "xuanhuan" },
  { id: "chuanyue", name: "穿越", dim: "type", value: "chuanyue" },
  { id: "mouxian", name: "冒險", dim: "type", value: "mouxian" },
  { id: "tuili", name: "推理", dim: "type", value: "tuili" },
  { id: "wuxia", name: "武俠", dim: "type", value: "wuxia" },
  { id: "gedou", name: "格鬥", dim: "type", value: "gedou" },
  { id: "zhanzheng", name: "戰爭", dim: "type", value: "zhanzheng" },
  { id: "rexie", name: "熱血", dim: "type", value: "rexie" },
  { id: "gaoxiao", name: "搞笑", dim: "type", value: "gaoxiao" },
  { id: "danuzhu", name: "大女主", dim: "type", value: "danuzhu" },
  { id: "dushi", name: "都市", dim: "type", value: "dushi" },
  { id: "zongcai", name: "總裁", dim: "type", value: "zongcai" },
  { id: "hougong", name: "後宮", dim: "type", value: "hougong" },
  { id: "richang", name: "日常", dim: "type", value: "richang" },
  { id: "hanman", name: "韓漫題材", dim: "type", value: "hanman" },
  { id: "shaonian", name: "少年", dim: "type", value: "shaonian" },
  { id: "qita", name: "其它", dim: "type", value: "qita" }
];
var CATEGORY_MAP = {};
for (var ci = 0; ci < CATEGORIES.length; ci++) {
  CATEGORY_MAP[CATEGORIES[ci].id] = CATEGORIES[ci];
}

var TYPE_OPTIONS = [
  { id: "", name: "全部" },
  { id: "lianai", name: "戀愛" },
  { id: "chunai", name: "純愛" },
  { id: "gufeng", name: "古風" },
  { id: "yineng", name: "異能" },
  { id: "xuanyi", name: "懸疑" },
  { id: "juqing", name: "劇情" },
  { id: "kehuan", name: "科幻" },
  { id: "qihuan", name: "奇幻" },
  { id: "xuanhuan", name: "玄幻" },
  { id: "chuanyue", name: "穿越" },
  { id: "mouxian", name: "冒險" },
  { id: "tuili", name: "推理" },
  { id: "wuxia", name: "武俠" },
  { id: "gedou", name: "格鬥" },
  { id: "zhanzheng", name: "戰爭" },
  { id: "rexie", name: "熱血" },
  { id: "gaoxiao", name: "搞笑" },
  { id: "danuzhu", name: "大女主" },
  { id: "dushi", name: "都市" },
  { id: "zongcai", name: "總裁" },
  { id: "hougong", name: "後宮" },
  { id: "richang", name: "日常" },
  { id: "hanman", name: "韓漫題材" },
  { id: "shaonian", name: "少年" },
  { id: "qita", name: "其它" }
];

var FILTER_GROUPS = [
  {
    id: "region",
    name: "地區",
    options: [
      { id: "", name: "全部" },
      { id: "cn", name: "國漫" },
      { id: "jp", name: "日本" },
      { id: "kr", name: "韓國" },
      { id: "en", name: "歐美" }
    ]
  },
  {
    id: "state",
    name: "進度",
    options: [
      { id: "", name: "全部" },
      { id: "serial", name: "連載中" },
      { id: "pub", name: "已完結" }
    ]
  },
  {
    id: "type",
    name: "題材",
    options: TYPE_OPTIONS
  },
  {
    id: "letter",
    name: "首字母",
    options: [
      { id: "", name: "全部" },
      { id: "ABCD", name: "ABCD" },
      { id: "EFGH", name: "EFGH" },
      { id: "IJKL", name: "IJKL" },
      { id: "MNOP", name: "MNOP" },
      { id: "QRST", name: "QRST" },
      { id: "UVW", name: "UVW" },
      { id: "XYZ", name: "XYZ" }
    ]
  }
];
var FILTER_ALLOWED = {};
FILTER_GROUPS.forEach(function (g) {
  var set = {};
  g.options.forEach(function (o) { set[o.id] = true; });
  FILTER_ALLOWED[g.id] = set;
});

function decodeHtml(text) {
  return String(text || "")
    .replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, "\"")
    .replace(/&#39;/g, "'")
    .replace(/&nbsp;/g, " ")
    .trim();
}

function stripTags(text) {
  return decodeHtml(String(text || "").replace(/<[^>]+>/g, " ")).replace(/\s+/g, " ").trim();
}

function headerValue(headers, name) {
  if (!headers) {
    return "";
  }
  var lower = name.toLowerCase();
  var keys = Object.keys(headers);
  for (var i = 0; i < keys.length; i++) {
    if (String(keys[i]).toLowerCase() === lower) {
      var v = headers[keys[i]];
      return String(Array.isArray(v) ? (v[0] || "") : (v || ""));
    }
  }
  return "";
}

function resolveUrl(location, currentUrl) {
  var loc = String(location || "").trim();
  if (!loc) {
    return "";
  }
  if (/^https?:\/\//i.test(loc)) {
    return loc;
  }
  var m = /^(https?:\/\/[^\/]+)/i.exec(String(currentUrl || ""));
  if (!m) {
    return loc;
  }
  if (loc.charAt(0) === "/") {
    return m[1] + loc;
  }
  var base = String(currentUrl || "").replace(/[?#].*$/, "");
  var slash = base.lastIndexOf("/");
  return (slash > 0 ? base.slice(0, slash + 1) : m[1] + "/") + loc;
}

// One request with manual redirect following (detail/chapter
// URLs 301 to a suffixed canonical id). If the host already
// follows redirects this is a no-op single hop.
function fetchOnce(url) {
  var current = url;
  for (var hop = 0; hop < 4; hop++) {
    var res = host.fetch({
      url: current,
      headers: { "User-Agent": USER_AGENT },
      timeoutMs: 25000,
      limit: 6 * 1024 * 1024,
      acceptStatus: [301, 302, 303, 307, 308, 400, 403, 404, 500]
    });
    var status = (res && res.status) || 200;
    if (status >= 300 && status < 400) {
      var next = resolveUrl(headerValue(res && res.headers, "location"), current);
      if (!next || next === current) {
        return { status: status, body: String((res && res.body) || "") };
      }
      current = next;
      continue;
    }
    return { status: status, body: String((res && res.body) || "") };
  }
  throw new Error("包子漫画重定向過多");
}

function fetchMirror(path) {
  var lastError = null;
  for (var i = 0; i < MIRRORS.length; i++) {
    try {
      var r = fetchOnce(MIRRORS[i] + path);
      if (r.body && r.body.indexOf("challenge_required") >= 0) {
        lastError = new Error("包子漫画鏡像需要人機驗證");
        continue;
      }
      if (r.status >= 200 && r.status < 300 && r.body) {
        return r.body;
      }
      lastError = new Error("包子漫画 HTTP " + r.status);
    } catch (e) {
      lastError = e;
    }
  }
  throw lastError || new Error("包子漫画鏡像均不可達");
}

function fetchJson(path) {
  var body = fetchMirror(path);
  var json;
  try {
    json = JSON.parse(body);
  } catch (e) {
    throw new Error("包子漫画返回數據解析失敗");
  }
  if (json && (json.result === false || json.code === "ERR_PARAMS")) {
    throw new Error("包子漫画：請求失敗");
  }
  return json;
}

function validCategory(category) {
  return !!CATEGORY_MAP[String(category)];
}

function categories() {
  return CATEGORIES.map(function (c) {
    return { id: c.id, name: c.name };
  });
}

function filters(category) {
  var cat = CATEGORY_MAP[String(category)];
  if (!cat) {
    return [];
  }
  var groups = [];
  FILTER_GROUPS.forEach(function (g) {
    if (g.id === cat.dim) {
      return;
    }
    groups.push({
      id: g.id,
      name: g.name,
      options: g.options.map(function (o) { return { id: o.id, name: o.name }; })
    });
  });
  return groups;
}

function filterValue(filtersArg, groupId) {
  if (!filtersArg) {
    return "";
  }
  var raw = String(filtersArg[groupId] || "");
  return FILTER_ALLOWED[groupId] && FILTER_ALLOWED[groupId][raw] ? raw : "";
}

function coverUrl(topicImg, comicId) {
  var img = String(topicImg || "").trim();
  if (!img) {
    img = comicId + ".jpg";
  }
  if (/^https?:\/\//i.test(img)) {
    return img.replace(/^http:\/\//i, "https://");
  }
  return COVER_BASE + img;
}

function cardsFromItems(list, categoryName) {
  var items = [];
  var seen = {};
  (list || []).forEach(function (it) {
    var id = String((it && it.comic_id) || "").trim();
    var title = String((it && it.name) || "").trim();
    if (!ID_RE.test(id) || !title || seen[id]) {
      return;
    }
    seen[id] = true;
    items.push({
      id: host.dramaId(id),
      source: host.source,
      sourceId: id,
      title: title,
      name: title,
      cover: coverUrl(it && it.topic_img, id),
      categoryName: categoryName || ""
    });
  });
  return items;
}

function catalogPage(page, category, filtersArg) {
  var cat = CATEGORY_MAP[String(category)];
  if (!cat) {
    throw new Error("包子漫画沒有分類 " + category);
  }
  var current = page > 0 ? page : 1;
  var params = { type: "all", region: "all", state: "all", filter: "*" };
  if (cat.dim !== "all") {
    params[cat.dim] = cat.value;
  }
  ["region", "state", "type"].forEach(function (dim) {
    if (dim !== cat.dim) {
      var v = filterValue(filtersArg, dim);
      if (v) {
        params[dim] = v;
      }
    }
  });
  var letter = filterValue(filtersArg, "letter");
  if (letter) {
    params.filter = letter;
  }
  var path = "/api/bzmhq/amp_comic_list?type=" + encodeURIComponent(params.type) +
    "&region=" + encodeURIComponent(params.region) +
    "&state=" + encodeURIComponent(params.state) +
    "&filter=" + encodeURIComponent(params.filter) +
    "&page=" + current + "&limit=" + PAGE_LIMIT + "&language=cn";
  var json = fetchJson(path);
  var items = cardsFromItems((json && json.items) || [], cat.name);
  return { items: items, hasMore: !!(json && typeof json.next === "string" && items.length > 0) };
}

function parseCardsHtml(html) {
  var items = [];
  var seen = {};
  var re = /<a href="\/comic\/([^"\/]+)" title="([^"]*)"[^>]*class="comics-card__poster[^"]*"[^>]*>\s*<amp-img[^>]*src="([^"]+)"/g;
  var m;
  while ((m = re.exec(String(html || ""))) !== null) {
    var id = m[1];
    if (!ID_RE.test(id) || seen[id]) {
      continue;
    }
    seen[id] = true;
    var title = decodeHtml(m[2]);
    if (!title) {
      continue;
    }
    items.push({
      id: host.dramaId(id),
      source: host.source,
      sourceId: id,
      title: title,
      name: title,
      cover: decodeHtml(m[3]).replace(/^http:\/\//i, "https://"),
      categoryName: ""
    });
  }
  return items;
}

function search(page, query, filtersArg) {
  var keyword = String(query || "").trim();
  if (!keyword || (page > 0 ? page : 1) > 1) {
    // The site search page has no pagination (page 2 repeats
    // page 1), so only page 1 is served.
    return { items: [], hasMore: false };
  }
  var html = fetchMirror("/search?q=" + encodeURIComponent(keyword));
  return { items: parseCardsHtml(html), hasMore: false };
}

function extract(pattern, text) {
  var m = new RegExp(pattern).exec(String(text || ""));
  return m ? stripTags(m[1]) : "";
}

function detail(sourceId) {
  var comicId = String(sourceId || "").trim();
  if (!ID_RE.test(comicId)) {
    throw new Error("包子漫画沒有找到這一部漫畫");
  }
  var html;
  try {
    html = fetchMirror("/comic/" + encodeURIComponent(comicId));
  } catch (e) {
    if (e && String(e.message || "").indexOf("404") >= 0) {
      throw new Error("包子漫画沒有找到這一部漫畫");
    }
    throw e;
  }
  // Strip style/script so class-name regexes cannot match CSS.
  html = html.replace(/<style[\s\S]*?<\/style>/gi, "").replace(/<script[\s\S]*?<\/script>/gi, "");
  var title = extract("comics-detail__title[^>]*>([\\s\\S]*?)<\\/", html);
  if (!title) {
    var tm = /<title>([^<]*)<\/title>/.exec(html);
    title = tm ? decodeHtml(tm[1]).split(" - ")[0].trim() : "";
  }
  if (!title) {
    throw new Error("包子漫画沒有找到這一部漫畫");
  }
  var author = extract("comics-detail__author[^>]*>([\\s\\S]*?)<\\/", html);
  var intro = extract("comics-detail__desc[^>]*>([\\s\\S]*?)<\\/", html);
  var tags = [];
  var tagRe = /class="tag"[^>]*>([\s\S]*?)<\/span>/g;
  var tm2;
  while ((tm2 = tagRe.exec(html)) !== null) {
    var name = stripTags(tm2[1]);
    if (name && name.indexOf("連載") < 0 && name.indexOf("连载") < 0 &&
        name.indexOf("完結") < 0 && name.indexOf("完结") < 0 && tags.indexOf(name) < 0) {
      tags.push(name);
    }
  }
  if (author && tags.indexOf(author) < 0) {
    tags.push(author);
  }
  var cover = "";
  var cm = /<amp-img[^>]*src="([^"]*\/cover\/[^"]*)"/.exec(html);
  if (cm) {
    cover = decodeHtml(cm[1]).replace(/^http:\/\//i, "https://");
  }
  if (!cover) {
    cover = COVER_BASE + comicId + ".jpg";
  }
  var seen = {};
  var raw = [];
  var chRe = /comic_id=[^&"]+(?:&amp;|&)section_slot=(\d+)(?:&amp;|&)chapter_slot=(\d+)"[^>]*>\s*<div[^>]*>\s*<span[^>]*>([^<]*)<\/span>/g;
  var m;
  while ((m = chRe.exec(html)) !== null) {
    var sec = parseInt(m[1], 10);
    var ch = parseInt(m[2], 10);
    var key = sec + "_" + ch;
    if (seen[key]) {
      continue;
    }
    seen[key] = true;
    raw.push({ sec: sec, ch: ch, key: key, name: decodeHtml(m[3]) });
  }
  raw.sort(function (a, b) { return (a.sec - b.sec) || (a.ch - b.ch); });
  var chapters = raw.map(function (c, i) {
    return {
      id: host.chapterId(comicId, c.key),
      source: host.source,
      title: c.name || ("第" + (i + 1) + "話"),
      currentEpisode: i + 1,
      pageUrl: MIRRORS[0] + "/comic/chapter/" + comicId + "/" + c.key + ".html",
      vip: false
    };
  });
  var drama = {
    id: host.dramaId(comicId),
    source: host.source,
    sourceId: comicId,
    title: title,
    name: title,
    intro: intro,
    cover: cover,
    tags: tags,
    categoryName: "",
    totalEpisode: chapters.length
  };
  return { drama: drama, chapters: chapters };
}

function parseChapterPages(html) {
  var out = [];
  var seen = {};
  var re = /<amp-img[^>]*id="chapter-img-[^"]*"[^>]*>/g;
  var m;
  while ((m = re.exec(String(html || ""))) !== null) {
    var tag = m[0];
    var ds = tag.match(/data-src="([^"]+)"/) || tag.match(/src="([^"]+)"/);
    if (!ds || !ds[1]) {
      continue;
    }
    var fixed = decodeHtml(ds[1])
      .replace(/^https?:\/\/[a-z0-9-]+\.bzcdn\.net\//i, "https://static-tw.baozimh.com/")
      .replace(/^http:\/\//i, "https://");
    if (fixed && !seen[fixed]) {
      seen[fixed] = true;
      out.push(fixed);
    }
  }
  return out;
}

function comicPages(task) {
  var chapter = (task && task.chapter) || {};
  var comicId = "";
  var chapterKey = "";
  var pm = /\/comic\/chapter\/([^\/]+)\/(\d+_\d+)\.html/.exec(String(chapter.pageUrl || ""));
  if (pm) {
    comicId = pm[1];
    chapterKey = pm[2];
  } else {
    var parts = String(chapter.id || "").split(":");
    if (parts.length >= 3) {
      comicId = parts[parts.length - 2];
      chapterKey = parts[parts.length - 1];
    }
  }
  if (!ID_RE.test(comicId) || !CHAPTER_KEY_RE.test(chapterKey)) {
    throw new Error("包子漫画這一話缺少頁面地址");
  }
  var out = [];
  var seen = {};
  var path = "/comic/chapter/" + comicId + "/" + chapterKey + ".html";
  for (var n = 2; n <= 12; n++) {
    var html = fetchMirror(path);
    parseChapterPages(html).forEach(function (u) {
      if (!seen[u]) {
        seen[u] = true;
        out.push(u);
      }
    });
    // Chapter HTML links to the suffixed canonical id, so the
    // next-subpage probe must not include the comic id.
    if (html.indexOf("/" + chapterKey + "_" + n + ".html") < 0) {
      break;
    }
    path = "/comic/chapter/" + comicId + "/" + chapterKey + "_" + n + ".html";
  }
  if (!out.length) {
    throw new Error("包子漫画這一話沒有頁面清單");
  }
  return { pages: out.map(function (url) { return { url: url }; }) };
}

var SUGGESTION_LIMIT = 10;
var SUGGESTION_CACHE_MS = 2 * 60 * 1000;

function suggestions(query) {
  // Fires while typing: never throw. A single page-1 search,
  // cached per query, failing soft with [].
  try {
    var keyword = String(query || "").trim();
    if (!keyword || keyword.length > 256) {
      return [];
    }
    var cacheKey = "suggest:" + keyword;
    try {
      var cached = host.cacheGet(cacheKey);
      if (typeof cached === "string" && cached) {
        var parsed = JSON.parse(cached);
        if (Array.isArray(parsed)) {
          return parsed;
        }
      } else if (Array.isArray(cached)) {
        return cached;
      }
    } catch (cacheError) {
      // No host cache (or a stale entry): fall through live.
    }
    var result = search(1, keyword);
    var items = (result && result.items) || [];
    var names = [];
    for (var i = 0; i < items.length && names.length < SUGGESTION_LIMIT; i++) {
      var title = String((items[i] && items[i].title) || "").trim();
      if (title && title !== keyword && names.indexOf(title) < 0) {
        names.push(title);
      }
    }
    try {
      host.cacheSet(cacheKey, JSON.stringify(names), SUGGESTION_CACHE_MS);
    } catch (cacheError) {
      // Caching is best-effort; the live result still stands.
    }
    return names;
  } catch (error) {
    return [];
  }
}

function resolveMedia(task) {
  throw new Error("漫畫模組不支援播放，請用漫畫閱讀器");
}

module.exports = {
  validCategory: validCategory,
  categories: categories,
  filters: filters,
  catalogPage: catalogPage,
  search: search,
  detail: detail,
  resolveMedia: resolveMedia,
  comicPages: comicPages,
  suggestions: suggestions
};
