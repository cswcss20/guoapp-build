package core

import (
	"os"
	"path/filepath"
	"testing"
)

// MacCMS 伺服器站源：按清單動態註冊（唔落盤做模組）、清單改咗
// 重新註冊/註銷、舊內置模組目錄遷移刪除。
func TestMacCmsSourcesRegisterAndMigrate(t *testing.T) {
	data := t.TempDir()
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: data}}, directory: data}
	t.Cleanup(func() {
		engine.registerMacCmsSources(nil)
	})

	engine.registerMacCmsSources([]macCmsSourceSpec{
		{ID: "maccms-test", Name: "測試源", API: "https://example.com/api.php/provide/vod/"},
		{ID: "BAD ID", Name: "x", API: "https://example.com/"},
		{ID: "maccms-badapi", Name: "x", API: "ftp://example.com/"},
	})
	if !nativeSourceAvailable("maccms-test") || !isMacCmsSource("maccms-test") {
		t.Fatal("maccms source was not registered")
	}
	if nativeSourceAvailable("maccms-badapi") {
		t.Fatal("invalid api spec was registered")
	}
	descriptor, ok := registeredDescriptor("maccms-test")
	if !ok || descriptor.Name != "測試源" || descriptor.BaseURL != "https://example.com" {
		t.Fatalf("descriptor = %+v, %v", descriptor, ok)
	}
	provider, ok := engine.downloader.provider("maccms-test")
	if !ok {
		t.Fatal("maccms source has no provider")
	}
	if _, searchable := providerAs[Searcher](provider); !searchable {
		t.Fatal("maccms provider lost search capability")
	}
	// 唔落盤：模組目錄唔應該有呢個 id。
	if _, err := os.Stat(filepath.Join(data, moduleDirectory, "maccms-test")); !os.IsNotExist(err) {
		t.Fatalf("maccms source was written as a module: %v", err)
	}

	// 清單改地址：Replace 後 BaseURL 跟住變。
	engine.registerMacCmsSources([]macCmsSourceSpec{
		{ID: "maccms-test", Name: "測試源", API: "https://mirror.example.com/api.php/provide/vod/"},
	})
	descriptor, _ = registeredDescriptor("maccms-test")
	if descriptor.BaseURL != "https://mirror.example.com" {
		t.Fatalf("api change did not re-register: %+v", descriptor)
	}

	// 清單刪源：註銷。
	engine.registerMacCmsSources(nil)
	if nativeSourceAvailable("maccms-test") || isMacCmsSource("maccms-test") {
		t.Fatal("removed maccms source is still registered")
	}

	// 遷移：舊內置模組目錄（1.0.0）刪走，非 1.0.0 嘅同名目錄保留。
	writeManifest := func(id, version string) {
		dir := filepath.Join(data, moduleDirectory, id)
		if err := os.MkdirAll(dir, 0o700); err != nil {
			t.Fatal(err)
		}
		raw := []byte(`{"id":"` + id + `","name":"x","version":"` + version + `","runtime":"js","api":1,"adult":false}`)
		if err := os.WriteFile(filepath.Join(dir, moduleManifest), raw, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	writeManifest("maccms-lzi", "1.0.0")
	writeManifest("maccms-ffzy", "1.0.1")
	engine.downloader.removeLegacyMacCmsModules()
	if _, err := os.Stat(filepath.Join(data, moduleDirectory, "maccms-lzi")); !os.IsNotExist(err) {
		t.Fatalf("legacy bundled maccms module was not removed: %v", err)
	}
	if _, err := os.Stat(filepath.Join(data, moduleDirectory, "maccms-ffzy")); err != nil {
		t.Fatalf("non-bundled version module dir was removed: %v", err)
	}

	// 遷移競態：舊內置模組目錄未刪走（先被當模組註冊）時，動態
	// 註冊唔可以因為 taken 跳過，要直接接管，否則之後 loadModules
	// 尾段註銷模組會令呢個源消失（+178 影視庫只剩量子資源）。
	Replace(SourceDescriptor{ID: "maccms-ffzy", Name: "舊模組"}, func(host Host) Provider { return nil })
	engine.registerMacCmsSources([]macCmsSourceSpec{
		{ID: "maccms-ffzy", Name: "非凡资源", API: "https://cj.ffzyapi.com/api.php/provide/vod/"},
	})
	if !isMacCmsSource("maccms-ffzy") {
		t.Fatal("legacy-occupied maccms source was not taken over by dynamic registration")
	}
	if descriptor, _ := registeredDescriptor("maccms-ffzy"); descriptor.Name != "非凡资源" {
		t.Fatalf("dynamic takeover did not replace descriptor: %+v", descriptor)
	}
	engine.registerMacCmsSources(nil)

	// 持久化：sync 後重讀檔案仍然註冊到。
	engine.syncMacCmsSources(macCmsDefaultSources)
	if !nativeSourceAvailable("maccms-lzi") {
		t.Fatal("default maccms sources were not registered")
	}
	fresh := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: data}}, directory: data}
	fresh.loadMacCmsSources()
	if !nativeSourceAvailable("maccms-hnzy") {
		t.Fatal("persisted maccms sources were not reloaded")
	}
}
