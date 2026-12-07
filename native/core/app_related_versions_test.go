package core

import (
	"context"
	"testing"
)

func TestRelatedVersionsManifestAndExport(t *testing.T) {
	directory := writeTestModule(t, `{"id":"versiontest","name":"版本测试","runtime":"js","api":1,"adult":false,"sameCodeVersions":true}`, `
module.exports = {
  relatedVersions(drama) {
    if (drama.id !== "versiontest:ABC-123") throw new Error("unexpected drama " + drama.id);
    return [
      { id: "versiontest:ABC-123", title: "同番號原版", badges: ["无码破解"] },
      { id: "versiontest:ABC-123-sub", title: "同番號中文字幕版", badges: ["中文字幕"] },
    ];
  },
};`)
	module, err := readModule(directory)
	if err != nil {
		t.Fatal(err)
	}
	if !module.descriptor().SameCodeVersions {
		t.Fatal("descriptor sameCodeVersions 應為 true")
	}
	if info := moduleInfo(module.manifest); !info.SameCodeVersions {
		t.Fatal("module info sameCodeVersions 應為 true")
	}
	p := module.provider(&moduleTestHost{state: map[string][]byte{}})
	versions, ok := p.(RelatedVersionsProvider)
	if !ok {
		t.Fatal("jsProvider 未實作 RelatedVersionsProvider")
	}
	items, err := versions.RelatedVersions(context.Background(), LibraryDrama{ID: "versiontest:ABC-123", Source: "versiontest", SourceID: "ABC-123", Title: "同番號原版"})
	if err != nil || len(items) != 2 || items[1].ID != "versiontest:ABC-123-sub" {
		t.Fatalf("relatedVersions = %d items, %v", len(items), err)
	}
	normalized := NativeNormalize(items[1])
	// 測試環境未註冊 versiontest 為來源，SplitProviderDramaID
	// 拆唔到 Source／SourceID（真機已註冊模組拆得到）；呢度
	// 只驗 normalize 保得住嘅欄位。
	if normalized.ID != "versiontest:ABC-123-sub" || normalized.Title != "同番號中文字幕版" || len(normalized.Badges) != 1 || normalized.Badges[0] != "中文字幕" {
		t.Fatalf("normalized = %+v", normalized)
	}
}

func TestRelatedVersionsMissingExportReturnsEmpty(t *testing.T) {
	directory := writeTestModule(t, `{"id":"plainversion","name":"普通测试","runtime":"js","api":1,"adult":false}`, `
module.exports = {
  categories() { return []; },
};`)
	module, err := readModule(directory)
	if err != nil {
		t.Fatal(err)
	}
	if module.descriptor().SameCodeVersions {
		t.Fatal("未申報 sameCodeVersions 應為 false")
	}
	p := module.provider(&moduleTestHost{state: map[string][]byte{}})
	versions, ok := p.(RelatedVersionsProvider)
	if !ok {
		t.Fatal("jsProvider 未實作 RelatedVersionsProvider")
	}
	items, err := versions.RelatedVersions(context.Background(), LibraryDrama{ID: "plainversion:x", Source: "plainversion", SourceID: "x", Title: "x"})
	if err != nil || len(items) != 0 {
		t.Fatalf("未導出 relatedVersions 應回空清單唔拋錯：items=%v err=%v", items, err)
	}
}
