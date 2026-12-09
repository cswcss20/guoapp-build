package core

import (
	"context"
	"errors"
	"path/filepath"
	"time"
)

// EPUB 單本上限 100MB、目錄總量上限 512MB。
const nativeEpubMaxBytes = 100 << 20
const nativeEpubCacheBytes = 512 << 20

var nativeEpubExts = map[string]bool{".epub": true}

func (engine *nativeEngine) nativeNovelText(ctx context.Context, input nativeInput) (any, error) {
	source, _, valid := SplitProviderDramaID(input.Drama.ID)
	if !valid {
		return nil, errors.New("剧集信息无效，请刷新剧库")
	}
	p, ok := engine.downloader.provider(source)
	if !ok {
		return nil, errors.New("请选择有效站源")
	}
	novel, ok := providerAs[NovelProvider](p)
	if !ok {
		return nil, errors.New("该站源不支持小说阅读")
	}
	task := Task{DramaID: input.Drama.ID, DramaTitle: input.Drama.Title, Chapter: input.Chapter, Index: input.Index, Total: input.Drama.Episodes}
	chapter, err := novel.NovelText(ctx, task)
	if err != nil {
		return nil, err
	}
	if len(chapter.Paragraphs) == 0 {
		return nil, errors.New("该章节暂时没有可阅读的内容")
	}
	return map[string]any{"chapter": chapter}, nil
}

// nativeDownloadEpubFile：下載一本 EPUB（帶模組媒體授權，
// 例如 WebDAV 嘅 AList），回本地快取路徑；解析喺 Dart 側做
//（純 Dart archive+xml，見 lib/ui/novel/epub_book.dart）。
// 用獨立 300 秒 ctx（同漫畫頁圖一樣），唔受動作 60 秒上限影響。
func (engine *nativeEngine) nativeDownloadEpubFile(ctx context.Context, input nativeInput) (any, error) {
	source, _, valid := SplitProviderDramaID(input.Drama.ID)
	if !valid {
		return nil, errors.New("剧集信息无效，请刷新剧库")
	}
	dlCtx, cancel := context.WithTimeout(withProxySource(context.Background(), source), 300*time.Second)
	defer cancel()
	path, err := engine.downloader.downloadAuthorizedFile(dlCtx, input.URL, input.Referer, filepath.Join(engine.cacheDirectory, "epub-v1"), nativeEpubExts, nativeEpubMaxBytes, nativeEpubCacheBytes, engine.downloader.comicClient)
	if err != nil {
		return nil, err
	}
	return map[string]any{"path": path}, nil
}
