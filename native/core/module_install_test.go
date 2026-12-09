package core

import (
	"archive/zip"
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func testModulePackage(t *testing.T, folder string, files map[string]string) string {
	t.Helper()
	var buffer bytes.Buffer
	archive := zip.NewWriter(&buffer)
	for name, content := range files {
		writer, err := archive.Create(folder + name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := writer.Write([]byte(content)); err != nil {
			t.Fatal(err)
		}
	}
	if err := archive.Close(); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(t.TempDir(), "module.zip")
	if err := os.WriteFile(file, buffer.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
	return file
}

func TestModuleInstallUpdateAndUninstall(t *testing.T) {
	example := filepath.Join("..", "module_example", "jsexample")
	manifest, err := os.ReadFile(filepath.Join(example, moduleManifest))
	if err != nil {
		t.Fatal(err)
	}
	code, err := os.ReadFile(filepath.Join(example, moduleEntry))
	if err != nil {
		t.Fatal(err)
	}
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	ctx := context.Background()
	t.Cleanup(func() {
		if _, err := engine.uninstallModule("jsexample"); err != nil {
			t.Fatal(err)
		}
	})

	if _, err := engine.prepareModule(ctx, testModulePackage(t, "", map[string]string{moduleManifest: string(manifest)}), "", "", false); err == nil || !strings.Contains(err.Error(), moduleEntry) {
		t.Fatalf("package without entry error = %v", err)
	}
	if _, err := engine.prepareModule(ctx, testModulePackage(t, "a/b/", map[string]string{moduleManifest: string(manifest), moduleEntry: string(code)}), "", "", false); err == nil {
		t.Fatal("deeply nested package was accepted")
	}

	first, err := engine.prepareModule(ctx, testModulePackage(t, "jsexample/", map[string]string{moduleManifest: string(manifest), moduleEntry: string(code), "README.md": "x"}), "", "", false)
	if err != nil || first.ID != "jsexample" || first.Installed || first.Token == "" {
		t.Fatalf("prepare = %+v, %v", first, err)
	}
	if registeredProviderSource("jsexample") {
		t.Fatal("prepare registered the module")
	}
	result, err := engine.installModule(first.Token, "")
	if err != nil || result["source"] != "jsexample" || !nativeSourceAvailable("jsexample") {
		t.Fatalf("install = %v, %v", result, err)
	}
	if _, err := os.Stat(filepath.Join(engine.downloader.moduleRoot(), "jsexample", "README.md")); !os.IsNotExist(err) {
		t.Fatalf("extra file was extracted: %v", err)
	}
	if _, err := engine.installModule(first.Token, ""); err == nil {
		t.Fatal("token was reusable")
	}
	before, _ := engine.downloader.provider("jsexample")

	updated := strings.Replace(string(manifest), `"id"`, `"aliases": ["jsexample-old"], "id"`, 1)
	second, err := engine.prepareModule(ctx, testModulePackage(t, "", map[string]string{moduleManifest: updated, moduleEntry: string(code)}), "", "", false)
	if err != nil || !second.Installed {
		t.Fatalf("update prepare = %+v, %v", second, err)
	}
	if _, err := engine.installModule(second.Token, ""); err != nil {
		t.Fatal(err)
	}
	if after, _ := engine.downloader.provider("jsexample"); after == before || canonicalProviderSource("jsexample-old") != "jsexample" {
		t.Fatal("update did not replace the provider")
	}

	clash := strings.Replace(string(manifest), `"id": "jsexample"`, `"id": "other", "aliases": ["jsexample-old"]`, 1)
	if clash == string(manifest) {
		t.Fatal("example manifest format changed")
	}
	if _, err := engine.prepareModule(ctx, testModulePackage(t, "", map[string]string{moduleManifest: clash, moduleEntry: string(code)}), "", "", false); err == nil || !strings.Contains(err.Error(), "重复") {
		t.Fatalf("alias conflict error = %v", err)
	}

	items, err := engine.modules()
	if err != nil || len(items) != 1 || items[0].ID != "jsexample" || items[0].Error != "" {
		t.Fatalf("modules = %+v, %v", items, err)
	}
	if _, err := engine.uninstallModule("../jsexample"); err == nil {
		t.Fatal("path traversal was accepted")
	}
	if _, err := engine.uninstallModule("jsexample"); err != nil || nativeSourceAvailable("jsexample") {
		t.Fatalf("uninstall left the module registered: %v", err)
	}
}

func TestPrepareModulePreservesConcurrentStagedTokens(t *testing.T) {
	example := filepath.Join("..", "module_example", "jsexample")
	manifest, err := os.ReadFile(filepath.Join(example, moduleManifest))
	if err != nil {
		t.Fatal(err)
	}
	code, err := os.ReadFile(filepath.Join(example, moduleEntry))
	if err != nil {
		t.Fatal(err)
	}
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	ctx := context.Background()
	t.Cleanup(func() {
		_, _ = engine.uninstallModule("jsexample")
	})

	pkg := testModulePackage(t, "", map[string]string{moduleManifest: string(manifest), moduleEntry: string(code)})
	first, err := engine.prepareModule(ctx, pkg, "", "", false)
	if err != nil {
		t.Fatal(err)
	}
	stale := filepath.Join(engine.cacheDirectory, modulePackageFolder, "00000000000000000000000000000000.zip")
	if err := os.WriteFile(stale, []byte("old"), 0o600); err != nil {
		t.Fatal(err)
	}
	expired := time.Now().Add(-2 * modulePackageTTL)
	if err := os.Chtimes(stale, expired, expired); err != nil {
		t.Fatal(err)
	}

	second, err := engine.prepareModule(ctx, pkg, "", "", false)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(stale); !os.IsNotExist(err) {
		t.Fatalf("expired staged package was not cleaned: %v", err)
	}
	if _, err := engine.installModule(first.Token, ""); err != nil {
		t.Fatalf("first token invalidated by second prepare: %v", err)
	}
	if _, err := engine.installModule(second.Token, ""); err != nil {
		t.Fatalf("second token failed: %v", err)
	}
}

func TestClearSourceCatalogCache(t *testing.T) {
	engine := &nativeEngine{
		downloader:       &Downloader{cfg: Config{dataDir: t.TempDir()}},
		cacheDirectory:   t.TempDir(),
		catalogs:         map[string][]LibraryDrama{},
		catalogStates:    map[string]nativeCatalogState{},
		categoryOptions:  map[string][]Category{},
		categoryVersions: map[string]string{},
		recommendations:  map[string]nativeRecommendationState{},
	}
	stale := LibraryDrama{ID: "nunuyy-1", Source: "nunuyy", Title: "舊版殘留", Episodes: 1, Badges: []string{"2030"}}
	other := LibraryDrama{ID: "mutefun-1", Source: "mutefun", Title: "唔關事", Episodes: 10}
	engine.catalogs["nunuyy"] = []LibraryDrama{stale}
	engine.catalogs["nunuyy|dianshiju"] = []LibraryDrama{stale}
	engine.catalogs["mutefun"] = []LibraryDrama{other}
	engine.catalogStates["nunuyy"] = nativeCatalogState{Page: 1, HasMore: true}
	engine.catalogStates["nunuyy|dianshiju"] = nativeCatalogState{Page: 1}
	engine.catalogStates["mutefun"] = nativeCatalogState{Page: 2}
	engine.categoryOptions["nunuyy"] = []Category{{ID: "dianshiju", Name: "電視劇"}}
	engine.categoryVersions["nunuyy"] = "v1"
	engine.recommendations[nativeRecommendationKey("nunuyy", "find_drama")] = nativeRecommendationState{Page: 1}
	engine.recommendations[nativeRecommendationKey("mutefun", "find_drama")] = nativeRecommendationState{Page: 1}

	// 空字串／唔存在嘅源唔應該郁到任何嘢。
	engine.clearSourceCatalogCache("")
	engine.clearSourceCatalogCache("missing")
	if len(engine.catalogs) != 3 || len(engine.catalogStates) != 3 {
		t.Fatalf("clearing a missing source touched the cache: %v / %v", engine.catalogs, engine.catalogStates)
	}

	engine.clearSourceCatalogCache("nunuyy")
	if len(engine.catalogs) != 1 || len(engine.catalogs["mutefun"]) != 1 {
		t.Fatalf("catalogs after clear = %v", engine.catalogs)
	}
	if len(engine.catalogStates) != 1 || engine.catalogStates["mutefun"].Page != 2 {
		t.Fatalf("states after clear = %v", engine.catalogStates)
	}
	if len(engine.categoryOptions) != 0 || len(engine.categoryVersions) != 0 {
		t.Fatalf("categories after clear = %v / %v", engine.categoryOptions, engine.categoryVersions)
	}
	if len(engine.recommendations) != 1 {
		t.Fatalf("recommendations after clear = %v", engine.recommendations)
	}

	// 盤檔都要同步清走：冷啟動讀返唔到舊數。
	body, err := os.ReadFile(filepath.Join(engine.cacheDirectory, "catalogs.json"))
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(body), "nunuyy") {
		t.Fatalf("disk cache still mentions nunuyy: %s", body)
	}
	if !strings.Contains(string(body), "mutefun") {
		t.Fatalf("disk cache lost the untouched source: %s", body)
	}
}
