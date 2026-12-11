package core

import (
	"encoding/json"
	"testing"
)

// +215：manifest 嘅 browserFetchAlways 要經 descriptor 落到 Dart。
// +214 只改咗 Dart，Go 呢三層漏咗，個旗標喺 encoding/json 嗰度
// 靜靜地抌咗，Dart 永遠讀到 false，橋接從來冇登記過。
func TestDescriptorCarriesBrowserFetchAlways(t *testing.T) {
	raw := []byte(`{"id":"missav","name":"MissAV","runtime":"js","api":1,"adult":true,"browserFetch":true,"browserFetchAlways":true}`)
	var manifest ModuleManifest
	if err := json.Unmarshal(raw, &manifest); err != nil {
		t.Fatalf("unmarshal manifest: %v", err)
	}
	if !manifest.BrowserFetchAlways {
		t.Fatal("manifest JSON did not parse browserFetchAlways")
	}
	if got := (&jsModule{manifest: manifest}).descriptor().BrowserFetchAlways; !got {
		t.Fatal("descriptor dropped browserFetchAlways")
	}

	// 冇申報時預設 false，舊模組行為不變。
	raw = []byte(`{"id":"missav","name":"MissAV","runtime":"js","api":1,"adult":true}`)
	var plain ModuleManifest
	if err := json.Unmarshal(raw, &plain); err != nil {
		t.Fatalf("unmarshal manifest: %v", err)
	}
	if (&jsModule{manifest: plain}).descriptor().BrowserFetchAlways {
		t.Fatal("descriptor defaulted browserFetchAlways to true")
	}
}
