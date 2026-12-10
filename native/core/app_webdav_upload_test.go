package core

import (
	"context"
	"encoding/json"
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
	// 影片同漫畫係兩次獨立上傳，影片 PUT 一定先；漫畫頁並行傳
	// （+208），0001/0002 次序唔保證，只對集合。
	if srv.puts[0] != wantPuts[0] {
		t.Fatalf("puts[0] = %q, want %q", srv.puts[0], wantPuts[0])
	}
	rest := map[string]bool{srv.puts[1]: true, srv.puts[2]: true}
	for _, want := range wantPuts[1:] {
		if !rest[want] {
			t.Fatalf("puts = %v, want %v", srv.puts, wantPuts)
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

// ---- AList / OpenList fallback tests ----

// alistFallbackTestServer：扮一個 WebDAV 寫入被拒（405）嘅 AList。
// mkcolStatus／putStatus 控制 WebDAV 嗰邊；propfindStatus 控制
// PROPFIND 回覆（目錄係咪存在）；loginOK 控制 /api/auth/login。
type alistFallbackTestServer struct {
	mu             sync.Mutex
	mkcolStatus    int
	propfindStatus int
	putStatus      int
	loginOK        bool
	mkcols         []string
	propfinds      []string
	webdavPuts     []string
	mkdirPaths     []string
	alistPuts      []string
	alistPutSize   map[string]int64
	alistAuth      []string
	loginCalls     int
}

func (s *alistFallbackTestServer) handler(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	w.Header().Set("Content-Type", "application/json")
	switch {
	case r.Method == "POST" && r.URL.Path == "/api/auth/login":
		s.loginCalls++
		if !s.loginOK {
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = w.Write([]byte(`{"code":401,"message":"password is incorrect","data":null}`))
			return
		}
		_, _ = w.Write([]byte(`{"code":200,"message":"success","data":{"token":"tok-123"}}`))
	case r.Method == "POST" && r.URL.Path == "/api/fs/mkdir":
		body, _ := io.ReadAll(r.Body)
		var req struct {
			Path string `json:"path"`
		}
		_ = json.Unmarshal(body, &req)
		s.mkdirPaths = append(s.mkdirPaths, req.Path)
		_, _ = w.Write([]byte(`{"code":200,"message":"success","data":null}`))
	case r.Method == "PUT" && r.URL.Path == "/api/fs/put":
		s.alistAuth = append(s.alistAuth, r.Header.Get("Authorization"))
		body, _ := io.ReadAll(r.Body)
		if s.alistPutSize == nil {
			s.alistPutSize = map[string]int64{}
		}
		fp := r.Header.Get("File-Path")
		s.alistPuts = append(s.alistPuts, fp)
		s.alistPutSize[fp] = int64(len(body))
		_, _ = w.Write([]byte(`{"code":200,"message":"success","data":null}`))
	case r.Method == "MKCOL":
		s.mkcols = append(s.mkcols, r.URL.Path)
		w.WriteHeader(s.mkcolStatus)
	case r.Method == "PROPFIND":
		s.propfinds = append(s.propfinds, r.URL.Path)
		w.WriteHeader(s.propfindStatus)
	case r.Method == "PUT":
		body, _ := io.ReadAll(r.Body)
		_ = body
		s.webdavPuts = append(s.webdavPuts, r.URL.Path)
		w.WriteHeader(s.putStatus)
	default:
		w.WriteHeader(http.StatusMethodNotAllowed)
	}
}

func alistFallbackManager(t *testing.T, srv *alistFallbackTestServer) *nativeDownloads {
	t.Helper()
	server := httptest.NewServer(http.HandlerFunc(srv.handler))
	t.Cleanup(server.Close)
	return webdavUploadTestManager(t, server.URL)
}

func TestWebDAVUploadAlistFallbackOnMkcol405(t *testing.T) {
	srv := &alistFallbackTestServer{mkcolStatus: 405, propfindStatus: 404, putStatus: 405, loginOK: true}
	manager := alistFallbackManager(t, srv)
	video := webdavUploadTestJob(t, manager, "")
	id, err := manager.startWebDAVUpload(video.ID)
	if err != nil {
		t.Fatalf("start upload: %v", err)
	}
	status := webdavWaitDone(t, manager, id)
	if state, _ := status["state"].(string); state != "done" {
		t.Fatalf("state = %v (%v)", status["state"], status["error"])
	}
	srv.mu.Lock()
	defer srv.mu.Unlock()
	if len(srv.webdavPuts) != 0 {
		t.Fatalf("webdavPuts = %v, want none (should fall back)", srv.webdavPuts)
	}
	if len(srv.mkdirPaths) != 1 || srv.mkdirPaths[0] != "/up" {
		t.Fatalf("mkdirPaths = %v, want [/up]", srv.mkdirPaths)
	}
	wantFilePath := webdavEncodePath("/up/測試劇 第01集.mp4")
	if len(srv.alistPuts) != 1 || srv.alistPuts[0] != wantFilePath {
		t.Fatalf("alistPuts = %v, want [%s]", srv.alistPuts, wantFilePath)
	}
	if srv.alistPutSize[wantFilePath] != 5 {
		t.Fatalf("alistPutSize = %v", srv.alistPutSize)
	}
	if len(srv.alistAuth) != 1 || srv.alistAuth[0] != "tok-123" {
		t.Fatalf("alistAuth = %v, want [tok-123]", srv.alistAuth)
	}
}

func TestWebDAVUploadMkcol405DirExists(t *testing.T) {
	// MKCOL 405 但 PROPFIND 話目錄存在：行返 WebDAV PUT，唔跌落 AList。
	srv := &alistFallbackTestServer{mkcolStatus: 405, propfindStatus: 200, putStatus: 201, loginOK: true}
	manager := alistFallbackManager(t, srv)
	video := webdavUploadTestJob(t, manager, "")
	id, err := manager.startWebDAVUpload(video.ID)
	if err != nil {
		t.Fatalf("start upload: %v", err)
	}
	status := webdavWaitDone(t, manager, id)
	if state, _ := status["state"].(string); state != "done" {
		t.Fatalf("state = %v (%v)", status["state"], status["error"])
	}
	srv.mu.Lock()
	defer srv.mu.Unlock()
	if len(srv.webdavPuts) != 1 || srv.webdavPuts[0] != "/up/測試劇 第01集.mp4" {
		t.Fatalf("webdavPuts = %v", srv.webdavPuts)
	}
	if len(srv.alistPuts) != 0 || srv.loginCalls != 0 {
		t.Fatalf("unexpected AList use: puts=%v loginCalls=%d", srv.alistPuts, srv.loginCalls)
	}
}

func TestWebDAVUploadAlistFallbackOnPut405(t *testing.T) {
	// MKCOL 得、PUT 405：嗰個檔轉 AList API 傳。
	srv := &alistFallbackTestServer{mkcolStatus: 201, propfindStatus: 404, putStatus: 405, loginOK: true}
	manager := alistFallbackManager(t, srv)
	video := webdavUploadTestJob(t, manager, "")
	id, err := manager.startWebDAVUpload(video.ID)
	if err != nil {
		t.Fatalf("start upload: %v", err)
	}
	status := webdavWaitDone(t, manager, id)
	if state, _ := status["state"].(string); state != "done" {
		t.Fatalf("state = %v (%v)", status["state"], status["error"])
	}
	srv.mu.Lock()
	defer srv.mu.Unlock()
	if len(srv.webdavPuts) != 1 {
		t.Fatalf("webdavPuts = %v, want 1 failed attempt", srv.webdavPuts)
	}
	wantFilePath := webdavEncodePath("/up/測試劇 第01集.mp4")
	if len(srv.alistPuts) != 1 || srv.alistPuts[0] != wantFilePath {
		t.Fatalf("alistPuts = %v, want [%s]", srv.alistPuts, wantFilePath)
	}
}

func TestWebDAVUploadAlistFallbackLoginFails(t *testing.T) {
	// 唔係 AList（登入失敗）：報返原本嘅 WebDAV 錯誤，唔提 AList。
	srv := &alistFallbackTestServer{mkcolStatus: 405, propfindStatus: 404, putStatus: 405, loginOK: false}
	manager := alistFallbackManager(t, srv)
	video := webdavUploadTestJob(t, manager, "")
	id, err := manager.startWebDAVUpload(video.ID)
	if err != nil {
		t.Fatalf("start upload: %v", err)
	}
	status := webdavWaitDone(t, manager, id)
	if state, _ := status["state"].(string); state != "failed" {
		t.Fatalf("state = %v, want failed", status["state"])
	}
	got, _ := status["error"].(string)
	if got != "WebDAV 创建文件夹失败：HTTP 405" {
		t.Fatalf("error = %q, want original WebDAV 405 error", got)
	}
}

func TestWebDAVUploadAlistFallbackPutLoginFails(t *testing.T) {
	srv := &alistFallbackTestServer{mkcolStatus: 201, propfindStatus: 404, putStatus: 405, loginOK: false}
	manager := alistFallbackManager(t, srv)
	video := webdavUploadTestJob(t, manager, "")
	id, err := manager.startWebDAVUpload(video.ID)
	if err != nil {
		t.Fatalf("start upload: %v", err)
	}
	status := webdavWaitDone(t, manager, id)
	if state, _ := status["state"].(string); state != "failed" {
		t.Fatalf("state = %v, want failed", status["state"])
	}
	got, _ := status["error"].(string)
	if got != "WebDAV 上传失败：HTTP 405" {
		t.Fatalf("error = %q, want original WebDAV 405 error", got)
	}
}
