package core

import (
	"context"
	"strings"
	"testing"
)

func TestNovelModuleCapabilityAndText(t *testing.T) {
	directory := writeTestModule(t, `{"id":"noveltest","name":"小说测试","runtime":"js","api":1,"adult":false,"novel":true,"shortVideo":true,"capabilities":["novel"]}`, `
module.exports = {
  categories() { return []; },
  catalogPage() { return { items: [], hasMore: false }; },
  detail() { return {}; },
  resolveMedia() { return {}; },
  novelText(task) {
    if (task.index === 1) {
      const big = "x".repeat(200 * 1024);
      return { title: "长章", paragraphs: [big, big, big, big] };
    }
    return { title: "第" + (task.index + 1) + "章", paragraphs: ["第一段", "第二段"], nextId: "ch2", prevId: "ch0" };
  },
};`)
	module, err := readModule(directory)
	if err != nil {
		t.Fatal(err)
	}
	descriptor := module.descriptor()
	if !descriptor.Novel || !descriptor.ShortVideo {
		t.Fatalf("descriptor novel/shortVideo = %v/%v", descriptor.Novel, descriptor.ShortVideo)
	}
	if info := moduleInfo(module.manifest); !info.Novel || !info.ShortVideo {
		t.Fatalf("module info novel/shortVideo = %v/%v", info.Novel, info.ShortVideo)
	}
	p := module.provider(&moduleTestHost{state: map[string][]byte{}})
	novel, ok := providerAs[NovelProvider](p)
	if !ok {
		t.Fatal("declared novel capability is missing")
	}
	chapter, err := novel.NovelText(context.Background(), Task{Index: 0})
	if err != nil || chapter.Title != "第1章" || len(chapter.Paragraphs) != 2 || chapter.Paragraphs[0] != "第一段" || chapter.NextID != "ch2" || chapter.PrevID != "ch0" {
		t.Fatalf("chapter = %+v, %v", chapter, err)
	}
	// 四段各 200KB 共 800KB 超出 512KB 上限：只保留頭兩段。
	long, err := novel.NovelText(context.Background(), Task{Index: 1})
	if err != nil || len(long.Paragraphs) != 2 {
		t.Fatalf("long chapter paragraphs = %d, %v", len(long.Paragraphs), err)
	}
}

func TestNovelCapabilityNotDeclared(t *testing.T) {
	directory := writeTestModule(t, `{"id":"plainnovel","name":"普通测试","runtime":"js","api":1,"adult":false}`, `
module.exports = {
  categories() { return []; },
  novelText() { return { title: "x", paragraphs: ["y"] }; },
};`)
	module, err := readModule(directory)
	if err != nil {
		t.Fatal(err)
	}
	if module.descriptor().Novel || module.descriptor().ShortVideo {
		t.Fatal("undeclared novel/shortVideo flags are set")
	}
	if _, ok := providerAs[NovelProvider](module.provider(&moduleTestHost{})); ok {
		t.Fatal("undeclared novel capability is exposed")
	}
}

func TestTruncateNovelParagraphs(t *testing.T) {
	big := strings.Repeat("x", 200<<10)
	kept := truncateNovelParagraphs([]string{big, big, big, big})
	if len(kept) != 2 {
		t.Fatalf("kept %d paragraphs, want 2", len(kept))
	}
	// 第一段本身超出上限仍至少保留第一段。
	oversized := strings.Repeat("y", 600<<10)
	if kept := truncateNovelParagraphs([]string{oversized, "tail"}); len(kept) != 1 || kept[0] != oversized {
		t.Fatalf("oversized first paragraph kept = %d paragraphs", len(kept))
	}
	// 剛好等於上限全部保留。
	half := strings.Repeat("z", 256<<10)
	if kept := truncateNovelParagraphs([]string{half, half}); len(kept) != 2 {
		t.Fatalf("exact-cap paragraphs kept = %d, want 2", len(kept))
	}
	if kept := truncateNovelParagraphs(nil); len(kept) != 0 {
		t.Fatalf("nil paragraphs kept = %d", len(kept))
	}
	if kept := truncateNovelParagraphs([]string{"a", "b"}); len(kept) != 2 {
		t.Fatalf("short paragraphs kept = %d, want 2", len(kept))
	}
}
