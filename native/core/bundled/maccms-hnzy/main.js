// MacCMS 通用源（红牛资源，https://www.hongniuzy2.com/api.php/provide/vod/）module for Hopeapp.
// Talks to a MacCMS V10 provide/vod JSON API （采集站）: ac=list for
// categories/catalog/search, ac=detail&ids= for detail. Playback lines
// come from vod_play_from / vod_play_url ($$$ lines, # episodes,
// name$url); lines whose episode URLs are direct .m3u8 links are
// playable as-is, share-page lines are skipped for playback.
// Categories: the API's parent types do not aggregate children, so
// only leaf types (type_pid != 0) are exposed.
var API = "https://www.hongniuzy2.com/api.php/provide/vod/";
var API_ORIGIN = "https://www.hongniuzy2.com";
var USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36";
var CLASS_CACHE_KEY = "maccms:class";
var CLASS_CACHE_TTL = 12 * 60 * 60 * 1000;

var CATEGORIES = null;

function str(value) {
  return value === undefined || value === null ? "" : String(value);
}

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

function apiGet(params, timeoutMs) {
  var query = [];
  for (var key in params) {
    if (params[key] !== undefined && params[key] !== null && params[key] !== "") {
      query.push(encodeURIComponent(key) + "=" + encodeURIComponent(String(params[key])));
    }
  }
  var res = host.fetch({
    url: API + "?" + query.join("&"),
    headers: { Referer: API_ORIGIN + "/", "User-Agent": USER_AGENT },
    timeoutMs: timeoutMs || 25000,
    limit: 6 * 1024 * 1024,
    acceptStatus: [400, 403, 404, 500]
  });
  var body = String(res.body || "");
  var data = null;
  try {
    data = JSON.parse(body);
  } catch (error) {
    data = null;
  }
  if (!data || typeof data !== "object") {
    throw new Error("红牛资源 接口没有返回有效数据");
  }
  if (data.code !== undefined && Number(data.code) !== 1) {
    throw new Error("红牛资源 接口返回错误：" + str(data.msg || data.code));
  }
  return data;
}

function loadCategories() {
  if (CATEGORIES) {
    return CATEGORIES;
  }
  try {
    var cached = host.cacheGet(CLASS_CACHE_KEY);
    if (typeof cached === "string" && cached) {
      var parsed = JSON.parse(cached);
      if (Array.isArray(parsed) && parsed.length) {
        CATEGORIES = parsed;
        return CATEGORIES;
      }
    }
  } catch (error) {}
  // categories() runs under the host's 5s quick-call budget, so keep
  // this fetch short; failures surface as an empty list and the page
  // offers 刷新.
  var data = apiGet({ ac: "list" }, 3500);
  var classes = Array.isArray(data["class"]) ? data["class"] : [];
  var leaves = [];
  var all = [];
  for (var i = 0; i < classes.length; i++) {
    var entry = classes[i] || {};
    var id = str(entry.type_id);
    var name = str(entry.type_name).trim();
    if (!id || !name) {
      continue;
    }
    all.push({ id: id, name: name });
    if (Number(entry.type_pid) !== 0) {
      leaves.push({ id: id, name: name });
    }
  }
  CATEGORIES = leaves.length ? leaves : all;
  try {
    host.cacheSet(CLASS_CACHE_KEY, JSON.stringify(CATEGORIES), CLASS_CACHE_TTL);
  } catch (error) {}
  return CATEGORIES;
}

function validCategory(category) {
  var id = str(category);
  if (id === "") {
    return true;
  }
  if (CATEGORIES) {
    for (var i = 0; i < CATEGORIES.length; i++) {
      if (CATEGORIES[i].id === id) {
        return true;
      }
    }
    return false;
  }
  return /^\d+$/.test(id);
}

function categories() {
  return loadCategories().slice();
}

function yearOf(vod) {
  var match = /^\d{4}/.exec(str(vod.vod_year));
  return match ? match[0] : "";
}

function serialOf(vod) {
  var value = parseInt(str(vod.vod_serial), 10);
  return isNaN(value) || value < 0 ? 0 : value;
}

function itemOf(vod) {
  var sourceId = str(vod.vod_id);
  var title = str(vod.vod_name).trim();
  return {
    id: host.dramaId(sourceId),
    source: host.source,
    sourceId: sourceId,
    title: title,
    name: title,
    cover: str(vod.vod_pic),
    remark: str(vod.vod_remarks),
    categoryName: str(vod.type_name),
    onlineDate: yearOf(vod),
    totalEpisode: serialOf(vod)
  };
}

function pageOf(data, page) {
  var list = Array.isArray(data.list) ? data.list : [];
  var items = [];
  for (var i = 0; i < list.length; i++) {
    var item = itemOf(list[i] || {});
    if (item.sourceId && item.title) {
      items.push(item);
    }
  }
  var pageCount = Number(data.pagecount) || 0;
  return { items: items, hasMore: items.length > 0 && page < pageCount };
}

function catalogPage(page, category) {
  var current = page > 0 ? page : 1;
  var params = { ac: "list", pg: current };
  if (str(category)) {
    params.t = str(category);
  }
  return pageOf(apiGet(params), current);
}

function search(page, query) {
  var keyword = str(query).trim();
  if (!keyword) {
    return { items: [], hasMore: false };
  }
  var current = page > 0 ? page : 1;
  return pageOf(apiGet({ ac: "list", wd: keyword, pg: current }), current);
}

// vod_play_from / vod_play_url: lines separated by "$$$" (detail) or
// "," (list), episodes by "#", each episode "name$url".
function playLines(vod) {
  var fromRaw = str(vod.vod_play_from);
  var urlRaw = str(vod.vod_play_url);
  var froms = fromRaw.indexOf("$$$") >= 0 ? fromRaw.split("$$$") : fromRaw.split(",");
  var urls = urlRaw.indexOf("$$$") >= 0 ? urlRaw.split("$$$") : urlRaw.split(",");
  var lines = [];
  for (var i = 0; i < urls.length; i++) {
    var eps = [];
    var parts = str(urls[i]).split("#");
    for (var j = 0; j < parts.length; j++) {
      var part = parts[j];
      if (!part) {
        continue;
      }
      var dollar = part.indexOf("$");
      var name = dollar >= 0 ? part.slice(0, dollar) : "";
      var url = dollar >= 0 ? part.slice(dollar + 1) : part;
      url = url.trim();
      if (/^https?:\/\//.test(url)) {
        eps.push({ name: name.trim(), url: url });
      }
    }
    if (eps.length) {
      lines.push({ name: str(froms[i]).trim() || ("線路" + (i + 1)), eps: eps });
    }
  }
  return lines;
}

function isM3u8Line(line) {
  for (var i = 0; i < line.eps.length; i++) {
    if (line.eps[i].url.indexOf(".m3u8") >= 0) {
      return true;
    }
  }
  return false;
}

// Prefer direct-m3u8 lines (share-page lines are not playable
// directly); among candidates take the one with most episodes.
function bestLineIndex(lines) {
  var best = -1;
  for (var i = 0; i < lines.length; i++) {
    if (!isM3u8Line(lines[i])) {
      continue;
    }
    if (best < 0 || lines[i].eps.length > lines[best].eps.length) {
      best = i;
    }
  }
  if (best >= 0) {
    return best;
  }
  for (var j = 0; j < lines.length; j++) {
    if (best < 0 || lines[j].eps.length > lines[best].eps.length) {
      best = j;
    }
  }
  return best;
}

// Same episode-number extraction as kkys: resolution tokens are not
// episode numbers.
function episodeNumberOf(label) {
  var text = str(label).trim();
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
    var bare = parseInt(text, 10);
    // Date-like labels (20221106) are not episode numbers.
    return bare <= 9999 ? bare : null;
  }
  match = /(\d+)/.exec(text);
  if (match) {
    var value = parseInt(match[1], 10);
    if (value <= 9999 && [480, 720, 1080, 1440, 2160].indexOf(value) < 0) {
      return value;
    }
  }
  return null;
}

function fetchDetail(sourceId) {
  var data = apiGet({ ac: "detail", ids: sourceId });
  var list = Array.isArray(data.list) ? data.list : [];
  if (!list.length) {
    throw new Error("红牛资源 没有找到这一部影片");
  }
  return list[0];
}

function detail(sourceId) {
  var sid = str(sourceId).trim();
  if (!sid) {
    throw new Error("红牛资源 剧集 ID 为空");
  }
  var vod = fetchDetail(sid);
  var title = str(vod.vod_name).trim() || sid;
  var actorsText = str(vod.vod_actor).trim();
  var directorText = str(vod.vod_director).trim();
  var desc = stripTags(vod.vod_content);
  var tags = [];
  var classParts = str(vod.vod_class).split(/[,，、\s]+/);
  for (var t = 0; t < classParts.length; t++) {
    var tag = classParts[t].trim();
    if (tag && tags.indexOf(tag) < 0) {
      tags.push(tag);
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
    id: host.dramaId(sid),
    source: host.source,
    sourceId: sid,
    title: title,
    name: title,
    intro: intro,
    cover: str(vod.vod_pic),
    tags: tags,
    categoryName: str(vod.type_name),
    onlineDate: yearOf(vod),
    totalEpisode: 0
  };
  var cast = [];
  if (actorsText) {
    var names = actorsText.split(/[,，、\/]+/);
    for (var a = 0; a < names.length && cast.length < 30; a++) {
      var actorName = names[a].trim();
      if (actorName) {
        cast.push({ name: actorName });
      }
    }
  }
  if (cast.length > 0) {
    drama.cast = cast;
  }
  var lines = playLines(vod);
  var best = bestLineIndex(lines);
  if (best < 0) {
    throw new Error("红牛资源 这一部影片暂无可播放的线路");
  }
  var line = lines[best];
  var chapters = [];
  for (var c = 0; c < line.eps.length; c++) {
    var ep = line.eps[c];
    var extracted = episodeNumberOf(ep.name);
    var number = extracted !== null ? extracted : (c + 1);
    // Display titles are plain episode numbers only (user convention
    // 2026-12-03); a single-item title becomes "1".
    var episodeTitle;
    if (line.eps.length === 1) {
      episodeTitle = "1";
    } else if (extracted !== null) {
      episodeTitle = String(extracted);
    } else if (ep.name) {
      episodeTitle = ep.name;
    } else {
      episodeTitle = String(number);
    }
    chapters.push({
      id: host.chapterId(sid, best + "-" + c),
      source: host.source,
      title: episodeTitle,
      currentEpisode: number,
      pageUrl: ep.url,
      referer: API_ORIGIN + "/",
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

function sourceIdOf(chapter) {
  var parts = String((chapter && chapter.id) || "").split(":");
  return parts.length >= 3 ? parts[1] : "";
}

function lineQuality(name) {
  var text = str(name);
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

function resolveMedia(task) {
  var chapter = (task && task.chapter) || {};
  var key = chapterKey(chapter);
  var keyMatch = /^(\d+)-(\d+)$/.exec(key);
  var sid = sourceIdOf(chapter);
  var options = [];
  var lastError = null;
  if (keyMatch && sid) {
    try {
      var vod = fetchDetail(sid);
      var lines = playLines(vod);
      var ownLine = parseInt(keyMatch[1], 10);
      var epIndex = parseInt(keyMatch[2], 10);
      var order = [];
      if (ownLine >= 0 && ownLine < lines.length) {
        order.push(ownLine);
      }
      for (var i = 0; i < lines.length; i++) {
        if (i !== ownLine && isM3u8Line(lines[i])) {
          order.push(i);
        }
      }
      var seen = {};
      for (var o = 0; o < order.length; o++) {
        var line = lines[order[o]];
        var ep = line.eps[epIndex];
        if (!ep || seen[ep.url]) {
          continue;
        }
        seen[ep.url] = true;
        options.push({
          url: ep.url,
          referer: API_ORIGIN + "/",
          quality: lineQuality(line.name),
          label: line.name
        });
      }
    } catch (error) {
      lastError = error;
    }
  }
  if (options.length === 0 && /^https?:\/\//.test(str(chapter.pageUrl))) {
    // Re-fetch unavailable (or chapter predates the key scheme): the
    // direct episode URL captured at detail time still plays.
    options.push({
      url: str(chapter.pageUrl),
      referer: str(chapter.referer) || (API_ORIGIN + "/"),
      quality: 0,
      label: ""
    });
  }
  if (options.length === 0) {
    throw lastError || new Error("红牛资源 这一集缺少播放地址");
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
  catalogPage: catalogPage,
  search: search,
  detail: detail,
  resolveMedia: resolveMedia
};
