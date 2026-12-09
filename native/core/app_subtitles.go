package core

import (
	"context"
	"path/filepath"
	"strings"
)

// 外掛字幕下載快取：解析播放嗰陣將模組申報嘅字幕檔下載成本地檔
//（帶模組媒體授權），播放器經 SubtitleTrack.uri 載入。單檔上限
// 2MB（srt/ass 純文字綽綽有餘），目錄總量上限 64MB。
const nativeSubtitleMaxBytes = 2 << 20
const nativeSubtitleCacheBytes = 64 << 20

var nativeSubtitleExts = map[string]bool{".srt": true, ".ass": true}

type nativeSubtitleCache struct {
	directory  string
	downloader *Downloader
}

func newNativeSubtitleCache(directory string, downloader *Downloader) *nativeSubtitleCache {
	return &nativeSubtitleCache{directory: filepath.Join(directory, "subtitles-v1"), downloader: downloader}
}

// nativeSubtitle 係一條已下載嘅外掛字幕：Label 顯示名，Path 本地檔路徑。
type nativeSubtitle struct {
	Label string `json:"label"`
	Path  string `json:"path"`
}

// fetchAll：逐條下載模組申報嘅字幕（失敗嗰條跳過，唔阻播放；
// label 為空用檔名，label 重複只留第一條，URL 無效／格式不符跳過）。
func (cache *nativeSubtitleCache) fetchAll(ctx context.Context, subtitles []MediaSubtitle, referer string) []nativeSubtitle {
	if cache == nil || len(subtitles) == 0 {
		return nil
	}
	var downloaded []nativeSubtitle
	seen := map[string]bool{}
	for _, subtitle := range subtitles {
		label := strings.TrimSpace(subtitle.Label)
		if label == "" {
			label = filepath.Base(strings.TrimSpace(subtitle.URL))
		}
		if label == "" || seen[label] {
			continue
		}
		seen[label] = true
		path, err := cache.downloader.downloadAuthorizedFile(ctx, subtitle.URL, referer, cache.directory, nativeSubtitleExts, nativeSubtitleMaxBytes, nativeSubtitleCacheBytes, nil)
		if err != nil {
			continue
		}
		downloaded = append(downloaded, nativeSubtitle{Label: label, Path: path})
	}
	return downloaded
}
