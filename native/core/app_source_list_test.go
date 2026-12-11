package core

import (
	"encoding/json"
	"strings"
	"testing"
)

// +215：descriptor 嘅 browserFetchAlways 要經 sourceList() 落到
// Dart 讀嘅 sources 清單（nativeSourceInfo 嘅 JSON key 一定要係
// browserFetchAlways，models.dart 係用呢個 key parse）。
func TestSourceListCarriesBrowserFetchAlways(t *testing.T) {
	descriptor := SourceDescriptor{ID: "bfa-test", Name: "BFA Test", BrowserFetch: true, BrowserFetchAlways: true}
	Register(descriptor, func(Host) Provider { return &registryTestProvider{descriptor: descriptor} })
	t.Cleanup(func() { Unregister("bfa-test") })

	engine := &nativeEngine{downloader: &Downloader{}}
	var found *nativeSourceInfo
	for _, info := range engine.sourceList() {
		if info.ID == "bfa-test" {
			info := info
			found = &info
		}
	}
	if found == nil {
		t.Fatal("sourceList did not include bfa-test")
	}
	if !found.BrowserFetchAlways {
		t.Fatal("sourceList dropped browserFetchAlways")
	}
	// Dart 讀嘅 JSON key 一定要啱。
	raw, err := json.Marshal(found)
	if err != nil {
		t.Fatalf("marshal source info: %v", err)
	}
	if !strings.Contains(string(raw), `"browserFetchAlways":true`) {
		t.Fatalf("source JSON missing browserFetchAlways:true: %s", raw)
	}
}
