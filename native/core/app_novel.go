package core

import (
	"context"
	"errors"
)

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
