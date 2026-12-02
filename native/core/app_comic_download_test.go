package core

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/json"
	"image/png"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func comicDownloadTestManager(t *testing.T, pages []ComicPage) (*nativeDownloads, nativeDownloadJob) {
	t.Helper()
	root := t.TempDir()
	engine := &nativeEngine{
		comics: comicTestCache(&http.Client{Timeout: 5 * time.Second}),
	}
	manager := &nativeDownloads{
		root:       root,
		engine:     engine,
		jobs:       map[string]*nativeDownloadRecord{},
		active:     map[string]context.CancelFunc{},
		converting: map[string]bool{},
	}
	engine.downloads = manager
	drama := LibraryDrama{ID: "jmcomic:test", Source: "jmcomic", Title: "测试漫画"}
	job := nativeDownloadJob{
		ID:         nativeDownloadID(drama.ID, 1),
		Drama:      drama,
		Chapter:    Chapter{ID: "c1", Title: "第1话"},
		Index:      1,
		Kind:       nativeComicKind,
		PagesTotal: len(pages),
		State:      "downloading",
		Created:    1,
	}
	manager.jobs[job.ID] = &nativeDownloadRecord{
		nativeDownloadJob: job,
		ComicPages:        pages,
	}
	return manager, job
}

func TestComicDownloadTransferAndCBZ(t *testing.T) {
	fastComicBackoff(t)
	var pngBuf bytes.Buffer
	if err := png.Encode(&pngBuf, rowImage(4, 8)); err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write(pngBuf.Bytes())
	}))
	defer server.Close()
	pages := []ComicPage{
		{URL: server.URL + "/1.png", Bands: 4},
		{URL: server.URL + "/2.png"},
		{URL: server.URL + "/3.png"},
	}
	manager, job := comicDownloadTestManager(t, pages)
	if err := manager.transferComic(context.Background(), job); err != nil {
		t.Fatal(err)
	}
	directory := manager.comicPagesDir(job)
	for i := range pages {
		info, err := os.Stat(filepath.Join(directory, comicPageFileName(i)))
		if err != nil || info.Size() <= 0 {
			t.Fatalf("page %d missing: %v", i+1, err)
		}
	}
	manifestData, err := os.ReadFile(filepath.Join(manager.jobDirectory(job), "manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	var manifest nativeComicManifest
	if err := json.Unmarshal(manifestData, &manifest); err != nil {
		t.Fatal(err)
	}
	if len(manifest.Pages) != 3 || manifest.Pages[0].File != "0001.jpg" {
		t.Fatalf("manifest = %+v", manifest)
	}
	record := manager.jobs[job.ID]
	record.State = "completed"
	record.PagesDone = 3
	if !manager.comicFilesValid(*record) {
		t.Fatal("comicFilesValid should be true after transfer")
	}
	local, ok := manager.comicLocalPages(job.Drama.ID, 1)
	if !ok || len(local) != 3 {
		t.Fatalf("comicLocalPages = %v, %v", local, ok)
	}
	if !manager.comicLocalFile(local[0].URL) {
		t.Fatal("comicLocalFile should accept downloaded page")
	}
	if manager.comicLocalFile(filepath.Join(t.TempDir(), "x.jpg")) {
		t.Fatal("comicLocalFile should reject paths outside downloads root")
	}
	result, err := manager.exportComicCBZ(job.ID)
	if err != nil {
		t.Fatal(err)
	}
	cbPath, _ := result["path"].(string)
	reader, err := zip.OpenReader(cbPath)
	if err != nil {
		t.Fatal(err)
	}
	defer reader.Close()
	if len(reader.File) != 3 {
		t.Fatalf("cbz entries = %d, want 3", len(reader.File))
	}
	for i, entry := range reader.File {
		if entry.Name != comicPageFileName(i) {
			t.Fatalf("entry %d = %s, want %s", i, entry.Name, comicPageFileName(i))
		}
	}
}

func TestComicDownloadResumeSkipsDonePages(t *testing.T) {
	fastComicBackoff(t)
	var pngBuf bytes.Buffer
	if err := png.Encode(&pngBuf, rowImage(4, 8)); err != nil {
		t.Fatal(err)
	}
	hits := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits++
		w.Write(pngBuf.Bytes())
	}))
	defer server.Close()
	pages := []ComicPage{{URL: server.URL + "/1.png"}, {URL: server.URL + "/2.png"}}
	manager, job := comicDownloadTestManager(t, pages)
	directory := manager.comicPagesDir(job)
	if err := os.MkdirAll(directory, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(directory, comicPageFileName(0)), pngBuf.Bytes(), 0600); err != nil {
		t.Fatal(err)
	}
	if err := manager.transferComic(context.Background(), job); err != nil {
		t.Fatal(err)
	}
	if hits != 1 {
		t.Fatalf("hits = %d, want 1 (first page already on disk)", hits)
	}
}

func TestComicDownloadPauseCancels(t *testing.T) {
	fastComicBackoff(t)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(2 * time.Second)
	}))
	defer server.Close()
	pages := []ComicPage{{URL: server.URL + "/1.png"}}
	manager, job := comicDownloadTestManager(t, pages)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if err := manager.transferComic(ctx, job); err == nil {
		t.Fatal("cancelled transfer should error")
	}
}
