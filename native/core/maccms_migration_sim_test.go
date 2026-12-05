package core

import (
	"os"
	"path/filepath"
	"sort"
	"testing"
)

// 模擬裝置升級序列：舊內置 MacCMS 模組目錄仲喺度（刪除失敗或
// 版本唔啱唔刪），行 init（loadModules+loadMacCmsSources）、
// setModuleKey（loadModules+loadMacCmsSources）、伺服器同步
// （syncMacCmsSources 六源）之後，sourceList 應該有齊六個源。
func TestMacCmsMigrationSimulation(t *testing.T) {
	example := filepath.Join("..", "module_example", "jsexample")
	code, err := os.ReadFile(filepath.Join(example, moduleEntry))
	if err != nil {
		t.Fatal(err)
	}

	legacyManifest := func(id, name, version string) []byte {
		return []byte(`{"id":"` + id + `","name":"` + name + `","version":"` + version + `","runtime":"js","api":1,"adult":false,"hosts":["*"],"capabilities":["search"],"baseUrl":"https://example.com"}`)
	}

	run := func(t *testing.T, version string) {
		data := t.TempDir()
		engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: data}}, directory: data}
		d := engine.downloader
		t.Cleanup(func() {
			engine.registerMacCmsSources(nil)
			loadedModules.Lock()
			for _, id := range legacyMacCmsModuleIDs {
				Unregister(id)
				delete(loadedModules.ids, id)
			}
			loadedModules.Unlock()
		})

		// 舊內置模組目錄（+175–+177 落盤）。
		for _, spec := range macCmsDefaultSources {
			dir := filepath.Join(data, moduleDirectory, spec.ID)
			if err := os.MkdirAll(dir, 0o700); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(filepath.Join(dir, moduleManifest), legacyManifest(spec.ID, spec.Name, version), 0o600); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(filepath.Join(dir, moduleEntry), code, 0o600); err != nil {
				t.Fatal(err)
			}
		}

		macIds := func() []string {
			var ids []string
			for _, info := range engine.sourceList() {
				if isMacCmsSource(info.ID) || isLegacyMacCmsModuleID(info.ID) {
					ids = append(ids, info.ID)
				}
			}
			sort.Strings(ids)
			return ids
		}
		want5 := []string{"maccms-bfzy", "maccms-ffzy", "maccms-hnzy", "maccms-jszy", "maccms-lzi"}
		want6 := []string{"maccms-bfzy", "maccms-ffzy", "maccms-hnzy", "maccms-jszy", "maccms-lzi", "maccms-yhzy"}

		// init 序列。
		d.loadModules()
		engine.loadMacCmsSources()
		if got := macIds(); len(got) != 5 {
			t.Fatalf("version %s after init: got %v want %v", version, got, want5)
		}

		// setModuleKey 序列。
		d.loadModules()
		engine.loadMacCmsSources()
		if got := macIds(); len(got) != 5 {
			t.Fatalf("version %s after setModuleKey: got %v want %v", version, got, want5)
		}

		// 伺服器同步六源（含新源 yhzy）。
		six := append(append([]macCmsSourceSpec{}, macCmsDefaultSources...),
			macCmsSourceSpec{ID: "maccms-yhzy", Name: "樱花资源", API: "https://example.com/api.php/provide/vod/"})
		engine.syncMacCmsSources(six)
		if got := macIds(); len(got) != 6 {
			t.Fatalf("version %s after sync: got %v want %v", version, got, want6)
		}

		// 同步後再 setModuleKey（登入後 fetchModuleKey 觸發）。
		d.loadModules()
		engine.loadMacCmsSources()
		if got := macIds(); len(got) != 6 {
			t.Fatalf("version %s after sync+setModuleKey: got %v want %v", version, got, want6)
		}
	}

	t.Run("deletable-1.0.0", func(t *testing.T) { run(t, "1.0.0") })
	t.Run("undeletable-1.0.1", func(t *testing.T) { run(t, "1.0.1") })
}
