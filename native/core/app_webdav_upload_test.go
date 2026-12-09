package core

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestWebDAVNormalizeAndURL(t *testing.T) {
	if got := webdavNormalizePath(""); got != "" {
		t.Fatalf("empty = %q", got)
	}
	if got := webdavNormalizePath("up//a///b/"); got != "/up/a/b" {
		t.Fatalf("normalize = %q", got)
	}
	if got := webdavNormalizePath("/"); got != "/" {
		t.Fatalf("root = %q", got)
	}
	if got := webdavEncodePath("/書名/第1話/0001.jpg"); got != "/%E6%9B%B8%E5%90%8D/%E7%AC%AC1%E8%A9%B1/0001.jpg" {
		t.Fatalf("encode = %q", got)
	}
	if got := webdavURL("https://example.com/dav", "/書名/a b.mp4"); got != "https://example.com/dav/%E6%9B%B8%E5%90%8D/a%20b.mp4" {
		t.Fatalf("url = %q", got)
	}
}

func TestWebDAVUploadConfig(t *testing.T) {
	if _, err := webdavUploadConfigFrom(nil); err == nil {
		t.Fatal("missing server should fail")
	}
	cfg, err := webdavUploadConfigFrom(map[string]any{
		"server": "192.168.1.2:5244/dav", "username": "u", "password": "p",
		"startPath": "/media", "uploadPath": "",
	})
	if err != nil {
		t.Fatal(err)
	}
	if cfg.server != "http://192.168.1.2:5244/dav" || cfg.uploadPath != "/media" {
		t.Fatalf("config = %+v", cfg)
	}
	cfg, err = webdavUploadConfigFrom(map[string]any{
		"server": "https://example.com/", "uploadPath": "/up/", "startPath": "/media",
	})
	if err != nil {
		t.Fatal(err)
	}
	if cfg.server != "https://example.com" || cfg.uploadPath != "/up" {
		t.Fatalf("config = %+v", cfg)
	}
}

func TestWebDAVVideoFileName(t *testing.T) {
	job := nativeDownloadJob{
		Drama:   LibraryDrama{Title: "測試劇", Episodes: 120},
		Chapter: Chapter{Title: "第3集"},
		Index:   3,
	}
	if got := webdavVideoFileName(job); got != "測試劇 第003集.mp4" {
		t.Fatalf("name = %q", got)
	}
}

type webdavTestServer struct {
	mu      sync.Mutex
	mkcols  []string
	puts    []string
	putSize map[string]int64
	auth    []string
}

func (s *webdavTestServer) handler(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.auth = append(s.auth, r.Header.Get("Authorization"))
	switch r.Method {
	case "MKCOL":
		s.mkcols = append(s.mkcols, r.URL.Path)
		w.WriteHeader(http.StatusCreated)
	case "PUT":
		body, _ := io.ReadAll(r.Body)
		if s.putSize == nil {
			s.putSize = map[string]int64{}
		}
		s.puts = append(s.puts, r.URL.Path)
		s.putSize[r.URL.Path] = int64(len(body))
		w.WriteHeader(http.StatusCreated)
	default:
		w.WriteHeader(http.StatusMethodNotAllowed)
	}
}

func webdavUploadTestManager(t *testing.T, serverURL string) *nativeDownloads {
	t.Helper()
	data := t.TempDir()
	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: data}}, directory: data}
	engine.downloader.client = &http.Client{}
	engine.downloader.setModuleSettings(map[string]map[string]any{
		"webdav": {
			"server": serverURL, "username": "user", "password": "pass",
			"startPath": "/media", "uploadPath": "/up",
		},
	})
	engine.registerMacCmsSources([]macCmsSourceSpec{
		{ID: "maccms-test", Name: "測試源", API: "https://example.com/api.php/provide/vod/"},
	})
	t.Cleanup(func() { engine.registerMacCmsSources(nil) })
	manager := &nativeDownloads{
		root: filepath.Join(data, "downloads"), engine: engine,
		jobs: map[string]*nativeDownloadRecord{}, active: map[string]context.CancelFunc{},
		converting: map[string]bool{}, uploads: map[string]*webdavUpload{},
	}
	engine.downloads = manager
	if err := os.MkdirAll(manager.root, 0700); err != nil {
		t.Fatal(err)
	}
	return manager
}

func webdavUploadTestJob(t *testing.T, manager *nativeDownloads, kind string) nativeDownloadRecord {
	t.Helper()
	drama := LibraryDrama{ID: "maccms-test:drama1", Source: "maccms-test", Title: "測試劇", Episodes: 12}
	job := nativeDownloadJob{
		ID: nativeDownloadID(drama.ID, 1), Drama: drama,
		Chapter: Chapter{ID: "c1", Title: "第1集"}, Index: 1,
		Kind: kind, State: "completed", Created: 1,
	}
	if kind == nativeComicKind {
		job.PagesTotal = 2
		record := &nativeDownloadRecord{nativeDownloadJob: job}
		dir := manager.comicPagesDir(job)
		if err := os.MkdirAll(dir, 0700); err != nil {
			t.Fatal(err)
		}
		for i := 0; i < 2; i++ {
			if err := os.WriteFile(filepath.Join(dir, comicPageFileName(i)), []byte("fake-jpg"), 0600); err != nil {
				t.Fatal(err)
			}
		}
		manager.jobs[job.ID] = record
		return *record
	}
	job.Bytes = 5
	record := &nativeDownloadRecord{nativeDownloadJob: job, File: "media.mp4"}
	dir := manager.jobDirectory(job)
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "media.mp4"), []byte("12345"), 0600); err != nil {
		t.Fatal(err)
	}
	manager.jobs[job.ID] = record
	return *record
}

func webdavWaitDone(t *testing.T, manager *nativeDownloads, id string) map[string]any {
	t.Helper()
	deadline := time.Now().Add(15 * time.Second)
	for time.Now().Before(deadline) {
		status, err := manager.webdavUploadStatus(id)
		if err != nil {
			t.Fatal(err)
		}
		if state, _ := status["state"].(string); state == "done" || state == "failed" {
			return status
		}
		time.Sleep(100 * time.Millisecond)
	}
	t.Fatal("upload did not finish in time")
	return nil
}

func TestWebDAVUploadVideoAndComic(t *testing.T) {
	srv := &webdavTestServer{}
	server := httptest.NewServer(http.HandlerFunc(srv.handler))
	defer server.Close()
	manager := webdavUploadTestManager(t, server.URL)

	video := webdavUploadTestJob(t, manager, "")
	id, err := manager.startWebDAVUpload(video.ID)
	if err != nil {
		t.Fatalf("start video upload: %v", err)
	}
	status := webdavWaitDone(t, manager, id)
	if state, _ := status["state"].(string); state != "done" {
		t.Fatalf("video upload state = %v (%v)", status["state"], status["error"])
	}
	if got, _ := status["remotePath"].(string); got != "/up/測試劇 第01集.mp4" {
		t.Fatalf("video remotePath = %q", got)
	}

	comic := webdavUploadTestJob(t, manager, nativeComicKind)
	id, err = manager.startWebDAVUpload(comic.ID)
	if err != nil {
		t.Fatalf("start comic upload: %v", err)
	}
	status = webdavWaitDone(t, manager, id)
	if state, _ := status["state"].(string); state != "done" {
		t.Fatalf("comic upload state = %v (%v)", status["state"], status["error"])
	}
	if got, _ := status["remotePath"].(string); got != "/up/測試劇/第1集" {
		t.Fatalf("comic remotePath = %q", got)
	}

	srv.mu.Lock()
	defer srv.mu.Unlock()
	for _, auth := range srv.auth {
		if auth != "Basic dXNlcjpwYXNz" {
			t.Fatalf("auth header = %q", auth)
		}
	}
	wantPuts := []string{"/up/測試劇 第01集.mp4", "/up/測試劇/第1集/0001.jpg", "/up/測試劇/第1集/0002.jpg"}
	if len(srv.puts) != len(wantPuts) {
		t.Fatalf("puts = %v, want %v", srv.puts, wantPuts)
	}
	for i, want := range wantPuts {
		if srv.puts[i] != want {
			t.Fatalf("puts[%d] = %q, want %q", i, srv.puts[i], want)
		}
	}
	if srv.putSize["/up/測試劇 第01集.mp4"] != 5 || srv.putSize["/up/測試劇/第1集/0001.jpg"] != 8 {
		t.Fatalf("put sizes = %v", srv.putSize)
	}
	for _, want := range []string{"/up", "/up/測試劇", "/up/測試劇/第1集"} {
		found := false
		for _, got := range srv.mkcols {
			if got == want {
				found = true
			}
		}
		if !found {
			t.Fatalf("mkcols = %v, missing %q", srv.mkcols, want)
		}
	}
}

func TestWebDAVUploadNotConfigured(t *testing.T) {
	manager := webdavUploadTestManager(t, "")
	manager.engine.downloader.setModuleSettings(map[string]map[string]any{"webdav": {}})
	video := webdavUploadTestJob(t, manager, "")
	if _, err := manager.startWebDAVUpload(video.ID); err == nil || !strings.Contains(err.Error(), "WebDAV 模块设置") {
		t.Fatalf("err = %v", err)
	}
}
