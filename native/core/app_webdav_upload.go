package core

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

// WebDAV 上傳：將已下載的影片／漫畫上傳到使用者自己的 WebDAV
// 伺服器（例如 AList）。伺服器、帳號、預設上傳路徑全部讀 WebDAV
// 模組設定（module id "webdav"；uploadPath 為空就用 startPath）。
// 影片只支援已處理成 mp4 的檔案（同「匯出」一樣規則，未轉換的
// HLS 要先轉換）；漫畫上傳成 <uploadPath>/<書名>/<話數>/0001.jpg…
// 文件夾，等 WebDAV 模組瀏覽返都睇到。目標檔案已存在就覆蓋。
// Digest 驗證不支援（同模組一樣，只做 HTTP Basic）。
// 上傳喺背景 goroutine 做（大檔案隨時超過橋接 70 秒上限），Dart
// 側經 start + status 輪詢進度，cancel 隨時取消。
// WebDAV 寫入被拒（405）時改行 AList／OpenList API（見
// app_webdav_alist.go）：MKCOL 405 先 PROPFIND 驗證目錄係咪真係
// 存在，唔存在／PUT 405 就轉 AList API；伺服器唔係 AList／
// OpenList（登入失敗）就報返原本嘅 WebDAV 錯誤。

const webdavUploadModuleID = "webdav"

// webdavUploadConcurrency：一次並行傳幾個檔（+208）。漫畫一話
// 有成百頁圖，逐個 PUT 會將 latency 疊加；4 個並行夠追速度，
// 又唔會一次開太多連線。
const webdavUploadConcurrency = 4

type webdavUploadConfig struct {
	server     string
	username   string
	password   string
	uploadPath string
}

func webdavSettingString(settings map[string]any, key string) string {
	if settings == nil {
		return ""
	}
	value, _ := settings[key].(string)
	return value
}

// webdavUploadConfigFrom：由 WebDAV 模組設定取值；server 必填，
// uploadPath 為空就用 startPath（再為空就用 "/"）。
func webdavUploadConfigFrom(settings map[string]any) (webdavUploadConfig, error) {
	cfg := webdavUploadConfig{}
	cfg.server = strings.TrimRight(strings.TrimSpace(webdavSettingString(settings, "server")), "/")
	if cfg.server != "" && !strings.Contains(cfg.server, "://") {
		cfg.server = "http://" + cfg.server
	}
	if cfg.server == "" {
		return cfg, errors.New("请先在 WebDAV 模块设置中填写服务器地址")
	}
	if _, err := url.Parse(cfg.server); err != nil {
		return cfg, errors.New("WebDAV 服务器地址无效，请检查模块设置")
	}
	cfg.username = strings.TrimSpace(webdavSettingString(settings, "username"))
	cfg.password = webdavSettingString(settings, "password")
	cfg.uploadPath = webdavNormalizePath(webdavSettingString(settings, "uploadPath"))
	if cfg.uploadPath == "" || cfg.uploadPath == "/" {
		cfg.uploadPath = webdavNormalizePath(webdavSettingString(settings, "startPath"))
	}
	if cfg.uploadPath == "" {
		cfg.uploadPath = "/"
	}
	return cfg, nil
}

// webdavNormalizePath：前導 "/"、合併重複 "/"、去尾 "/"（根目錄除外）。
func webdavNormalizePath(p string) string {
	p = strings.TrimSpace(p)
	if p == "" {
		return ""
	}
	if p[0] != '/' {
		p = "/" + p
	}
	for strings.Contains(p, "//") {
		p = strings.ReplaceAll(p, "//", "/")
	}
	if len(p) > 1 {
		p = strings.TrimRight(p, "/")
	}
	return p
}

// webdavEncodePath：逐段 percent-encode（同 WebDAV 模組 encodePath）。
func webdavEncodePath(p string) string {
	parts := strings.Split(p, "/")
	for i, part := range parts {
		parts[i] = url.PathEscape(part)
	}
	return strings.Join(parts, "/")
}

func webdavURL(server, remotePath string) string {
	return server + webdavEncodePath(remotePath)
}

type webdavUploadFile struct {
	localPath  string
	remotePath string
	size       int64
}

type webdavUpload struct {
	id         string
	jobID      string
	kind       string // "video" | "comic"
	remotePath string // 影片：完整目標路徑；漫畫：目標文件夾
	files      []webdavUploadFile
	state      string // uploading | done | failed
	done       int
	total      int
	fileDone   int64 // 已完成檔案的 bytes 總和
	fileUploaded []int64 // 每檔已讀 bytes（並行進度匯總用）
	fileFinished []bool // 每檔已傳完（匯總時唔再計佢嘅在途 bytes）
	totalBytes int64
	err        string
	cancel     context.CancelFunc
	mu         sync.Mutex
}

func webdavUploadID() string {
	raw := make([]byte, 8)
	if _, err := rand.Read(raw); err != nil {
		return fmt.Sprintf("up-%d", time.Now().UnixNano())
	}
	return hex.EncodeToString(raw)
}

// webdavVideoFileName：同匯出命名一致（書名 + 零補齊集數）。
func webdavVideoFileName(job nativeDownloadJob) string {
	width := max(2, len(strconv.Itoa(max(job.Index, job.Drama.Episodes))))
	return nativeDownloadFolderName(job.Drama.Title) + " 第" + fmt.Sprintf("%0*d", width, job.Index) + "集.mp4"
}

func (manager *nativeDownloads) startWebDAVUpload(jobID string) (string, error) {
	manager.mu.Lock()
	record := manager.jobs[jobID]
	if record == nil {
		manager.mu.Unlock()
		return "", errors.New("下载任务不存在，请刷新列表")
	}
	job := record.nativeDownloadJob
	if !nativeDownloadAvailable(job) {
		manager.mu.Unlock()
		return "", errNativeBuildSource
	}
	if job.State != "completed" {
		manager.mu.Unlock()
		return "", errors.New("该任务还没有下载完成，暂时不能上传")
	}
	if !manager.localFilesValid(*record) {
		manager.mu.Unlock()
		return "", errors.New("本地文件缺失或不完整，请重新下载")
	}
	manager.mu.Unlock()

	cfg, err := webdavUploadConfigFrom(manager.engine.downloader.moduleSettingsFor(webdavUploadModuleID))
	if err != nil {
		return "", err
	}
	upload, err := manager.buildWebDAVUpload(*record, cfg)
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithCancel(context.Background())
	upload.cancel = cancel
	manager.uploadsMu.Lock()
	// 清走已完結的舊上傳記錄（Dart 側已經輪詢完）。
	for id, old := range manager.uploads {
		old.mu.Lock()
		terminal := old.state == "done" || old.state == "failed"
		old.mu.Unlock()
		if terminal {
			delete(manager.uploads, id)
		}
	}
	manager.uploads[upload.id] = upload
	manager.uploadsMu.Unlock()
	go manager.runWebDAVUpload(ctx, upload, cfg)
	return upload.id, nil
}

// buildWebDAVUpload：按任務種類列出要傳的檔案（影片一個 mp4；
// 漫畫成話頁圖），並算出目標路徑。
func (manager *nativeDownloads) buildWebDAVUpload(record nativeDownloadRecord, cfg webdavUploadConfig) (*webdavUpload, error) {
	job := record.nativeDownloadJob
	upload := &webdavUpload{
		id:    webdavUploadID(),
		jobID: job.ID,
		state: "uploading",
	}
	if job.Kind == nativeComicKind {
		if !manager.comicFilesValid(record) {
			return nil, errors.New("漫画页面文件缺失或不完整，请重新下载")
		}
		book := nativeDownloadFolderName(job.Drama.Title)
		chapter := strings.TrimSpace(job.Chapter.Title)
		if chapter == "" {
			chapter = fmt.Sprintf("第%d话", job.Index)
		}
		chapter = nativeDownloadFolderName(chapter)
		dir := path.Join(cfg.uploadPath, book, chapter)
		upload.kind = "comic"
		upload.remotePath = dir
		directory := manager.comicPagesDir(job)
		for i := 0; i < job.PagesTotal; i++ {
			name := comicPageFileName(i)
			localPath := filepath.Join(directory, name)
			info, err := os.Stat(localPath)
			if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 {
				return nil, errors.New("漫画页面文件缺失或不完整，请重新下载")
			}
			upload.files = append(upload.files, webdavUploadFile{
				localPath: localPath, remotePath: dir + "/" + name, size: info.Size()})
			upload.totalBytes += info.Size()
		}
	} else {
		var localPath string
		if record.Output != "" {
			localPath = manager.outputFile(record.Output)
		} else if record.File == "media.mp4" {
			localPath = filepath.Join(manager.jobDirectory(job), record.File)
		} else {
			return nil, errors.New("该集还没有处理成 mp4，请先转换后再上传")
		}
		info, err := os.Stat(localPath)
		if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 {
			return nil, errors.New("本地文件缺失或不完整，请重新下载")
		}
		upload.kind = "video"
		upload.remotePath = path.Join(cfg.uploadPath, webdavVideoFileName(job))
		upload.files = []webdavUploadFile{{
			localPath: localPath, remotePath: upload.remotePath, size: info.Size()}}
		upload.totalBytes = info.Size()
	}
	upload.total = len(upload.files)
	if upload.total == 0 {
		return nil, errors.New("没有可以上传的文件")
	}
	upload.fileUploaded = make([]int64, upload.total)
	upload.fileFinished = make([]bool, upload.total)
	return upload, nil
}

func (manager *nativeDownloads) runWebDAVUpload(ctx context.Context, upload *webdavUpload, cfg webdavUploadConfig) {
	client := &http.Client{Transport: manager.engine.downloader.client.Transport}
	err := manager.uploadFiles(ctx, client, upload, cfg)
	upload.mu.Lock()
	if err != nil {
		upload.state = "failed"
		upload.err = PublicError(err).Error()
	} else {
		upload.state = "done"
	}
	upload.mu.Unlock()
}

func (manager *nativeDownloads) uploadFiles(ctx context.Context, client *http.Client, upload *webdavUpload, cfg webdavUploadConfig) error {
	if len(upload.files) == 0 {
		return errors.New("没有可以上传的文件")
	}
	// 先建齊目標文件夾（漫畫要 uploadPath/書名/話數三層，影片一層）。
	// MKCOL 405＋目錄唔存在 → 轉 AList API；伺服器唔係 AList／
	// OpenList 就報返原本嘅 WebDAV 405 錯誤。
	useAlist := false
	var origErr error
	if err := webdavEnsureDir(ctx, client, cfg, path.Dir(upload.files[0].remotePath)); err != nil {
		if errors.Is(err, errWebdavNeedsAlist) {
			useAlist = true
			origErr = errors.New("WebDAV 创建文件夹失败：HTTP 405")
		} else {
			return err
		}
	}
	alist := &alistUploader{client: client, cfg: cfg}
	// AList fallback 狀態（useAlist／origErr／alistReady）由並行
	// worker 共用，switchMu 保護：第一次轉 AList API 嗰陣，經
	// API 逐層開好目標文件夾（容忍已存在）。登入失敗（唔係
	// AList／OpenList）回 errAlistNotAvailable，等上層報返原本
	// 嘅 WebDAV 錯誤。
	alistReady := false
	var switchMu sync.Mutex
	isAlist := func() bool {
		switchMu.Lock()
		defer switchMu.Unlock()
		return useAlist
	}
	setUseAlist := func(err error) {
		switchMu.Lock()
		defer switchMu.Unlock()
		useAlist = true
		origErr = err
	}
	// switchToAlist：第一次轉 AList API 嗰陣，經 API 逐層開好
	// 目標文件夾（容忍已存在）。登入失敗（唔係 AList／OpenList）
	// 回 errAlistNotAvailable，等上層報返原本嘅 WebDAV 錯誤。
	switchToAlist := func(workCtx context.Context) error {
		switchMu.Lock()
		defer switchMu.Unlock()
		if alistReady {
			return nil
		}
		if err := alist.ensureDir(workCtx, alistUploadDir(upload)); err != nil {
			return err
		}
		alistReady = true
		return nil
	}
	// putOne：傳一個檔。WebDAV PUT 405 就即場轉 AList API
	// （之後嘅檔都行 AList，唔使逐個再試 PUT 405）。行 AList
	// 之前先經 switchToAlist 開好目標文件夾。
	putOne := func(workCtx context.Context, index int, file *webdavUploadFile) error {
		if isAlist() {
			if err := switchToAlist(workCtx); err != nil {
				return err
			}
			return alist.putFile(workCtx, index, file, upload)
		}
		if err := webdavPutFile(workCtx, client, cfg, index, file, upload); err != nil {
			if !errors.Is(err, errWebdavNeedsAlist) {
				return err
			}
			setUseAlist(errors.New("WebDAV 上传失败：HTTP 405"))
			if err := switchToAlist(workCtx); err != nil {
				return err
			}
			return alist.putFile(workCtx, index, file, upload)
		}
		return nil
	}
	// 並行傳檔（+208）：漫畫一話有成百頁圖，逐個 PUT 會將
	// latency 疊加，一次最多 webdavUploadConcurrency 個檔並行。
	// 其餘行為不變：覆寫、進度匯總、取消、AList fallback。
	// 失敗即停：第一個錯即取消其餘在途請求，未開始嘅檔唔再傳，
	// 回嘅係第一個失敗（按發生時間）；AList 登入失敗就報返原本
	// 嘅 WebDAV 錯誤。傳檔先後次序唔再保證（測試對比 puts 要
	// 用集合，唔好逐個對次序）。
	workCtx, cancelWork := context.WithCancel(ctx)
	defer cancelWork()
	sem := make(chan struct{}, webdavUploadConcurrency)
	var wg sync.WaitGroup
	var errMu sync.Mutex
	var firstErr error
	for i := range upload.files {
		if err := workCtx.Err(); err != nil {
			break
		}
		sem <- struct{}{}
		wg.Add(1)
		go func(index int, file *webdavUploadFile) {
			defer wg.Done()
			defer func() { <-sem }()
			if err := workCtx.Err(); err != nil {
				return
			}
			if err := putOne(workCtx, index, file); err != nil {
				errMu.Lock()
				if firstErr == nil {
					firstErr = err
					cancelWork()
				}
				errMu.Unlock()
				return
			}
			upload.mu.Lock()
			upload.done++
			upload.fileDone += file.size
			// 呢個檔傳完：匯總進度唔再計佢嘅在途 bytes（見
			// webdavUploadStatus），其他檔仲傳緊唔受影響。
			upload.fileFinished[index] = true
			upload.mu.Unlock()
		}(i, &upload.files[i])
	}
	wg.Wait()
	// 用戶取消（Dart 側 cancelWebDAVUpload）：在途 PUT 回嘅
	// ctx 錯誤唔好當傳檔失敗報，照舊回「上传已取消」。
	if err := ctx.Err(); err != nil {
		return errors.New("上传已取消")
	}
	if firstErr != nil {
		if errors.Is(firstErr, errAlistNotAvailable) {
			switchMu.Lock()
			defer switchMu.Unlock()
			return origErr
		}
		return firstErr
	}
	return nil
}

func (manager *nativeDownloads) webdavUploadStatus(id string) (map[string]any, error) {
	manager.uploadsMu.Lock()
	upload := manager.uploads[id]
	manager.uploadsMu.Unlock()
	if upload == nil {
		return nil, errors.New("上传任务不存在")
	}
	upload.mu.Lock()
	defer upload.mu.Unlock()
	// 並行進度：已完成檔案計 fileDone，未完成嘅計各自已讀
	// bytes 總和（傳完嗰檔唔再計，避免同 fileDone 重複）。
	var inFlight int64
	for i := range upload.files {
		if !upload.fileFinished[i] {
			inFlight += upload.fileUploaded[i]
		}
	}
	return map[string]any{
		"id": upload.id, "jobId": upload.jobID, "kind": upload.kind,
		"state": upload.state, "done": upload.done, "total": upload.total,
		"uploadedBytes": upload.fileDone + inFlight, "totalBytes": upload.totalBytes,
		"remotePath": upload.remotePath, "error": upload.err,
	}, nil
}

func (manager *nativeDownloads) cancelWebDAVUpload(id string) error {
	manager.uploadsMu.Lock()
	upload := manager.uploads[id]
	manager.uploadsMu.Unlock()
	if upload == nil {
		return errors.New("上传任务不存在")
	}
	upload.mu.Lock()
	running := upload.state == "uploading"
	upload.mu.Unlock()
	if running && upload.cancel != nil {
		upload.cancel()
	}
	return nil
}

// webdavEnsureDir：由根逐層 MKCOL。405 唔直接當成功：先
// PROPFIND 驗證目錄係咪真係存在，存在先當成功；唔存在就回
// errWebdavNeedsAlist，等上層轉 AList API。
func webdavEnsureDir(ctx context.Context, client *http.Client, cfg webdavUploadConfig, dir string) error {
	dir = webdavNormalizePath(dir)
	if dir == "/" {
		return nil
	}
	current := ""
	for _, part := range strings.Split(strings.TrimPrefix(dir, "/"), "/") {
		if part == "" {
			continue
		}
		current += "/" + part
		if err := webdavMkcol(ctx, client, cfg, current); err != nil {
			return err
		}
	}
	return nil
}

func webdavMkcol(ctx context.Context, client *http.Client, cfg webdavUploadConfig, dir string) error {
	req, err := http.NewRequestWithContext(ctx, "MKCOL", webdavURL(cfg.server, dir), nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", UserAgent)
	if cfg.username != "" {
		req.SetBasicAuth(cfg.username, cfg.password)
	}
	resp, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("连接 WebDAV 服务器失败：%w", err)
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, resp.Body)
	switch resp.StatusCode {
	case http.StatusCreated:
		return nil
	case http.StatusMethodNotAllowed:
		// 405 未必係「已存在」：有啲盤（例如 PikPak 掛載）係
		// 拒寫先回 405。PROPFIND 驗證目錄真係存在先當成功，
		// 否則回信號等上層轉 AList API。
		if webdavDirExists(ctx, client, cfg, dir) {
			return nil
		}
		return errWebdavNeedsAlist
	case http.StatusUnauthorized, http.StatusForbidden:
		return fmt.Errorf("WebDAV 服务器拒绝访问（%d），请检查用户名和密码", resp.StatusCode)
	case http.StatusConflict:
		return fmt.Errorf("无法创建文件夹 %s，请检查预设上传路径", dir)
	default:
		return fmt.Errorf("WebDAV 创建文件夹失败：HTTP %d", resp.StatusCode)
	}
}

// webdavDirExists：PROPFIND 問目錄係咪存在（200／207 當存在；
// 404／其他一律當唔存在，等上層轉 AList API 再試）。
func webdavDirExists(ctx context.Context, client *http.Client, cfg webdavUploadConfig, dir string) bool {
	req, err := http.NewRequestWithContext(ctx, "PROPFIND", webdavURL(cfg.server, dir), nil)
	if err != nil {
		return false
	}
	req.Header.Set("User-Agent", UserAgent)
	req.Header.Set("Depth", "0")
	if cfg.username != "" {
		req.SetBasicAuth(cfg.username, cfg.password)
	}
	resp, err := client.Do(req)
	if err != nil {
		return false
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, resp.Body)
	return resp.StatusCode == http.StatusOK || resp.StatusCode == 207
}

type webdavProgressReader struct {
	reader    io.Reader
	upload    *webdavUpload
	fileIndex int
}

func (r *webdavProgressReader) Read(p []byte) (int, error) {
	n, err := r.reader.Read(p)
	if n > 0 {
		r.upload.mu.Lock()
		r.upload.fileUploaded[r.fileIndex] += int64(n)
		r.upload.mu.Unlock()
	}
	return n, err
}

func webdavPutFile(ctx context.Context, client *http.Client, cfg webdavUploadConfig, fileIndex int, file *webdavUploadFile, upload *webdavUpload) error {
	f, err := openWebDAVUploadFile(file)
	if err != nil {
		return err
	}
	defer f.Close()
	size, err := webdavUploadFileSize(f)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPut, webdavURL(cfg.server, file.remotePath),
		&webdavProgressReader{reader: f, upload: upload, fileIndex: fileIndex})
	if err != nil {
		return err
	}
	req.ContentLength = size
	req.Header.Set("User-Agent", UserAgent)
	req.Header.Set("Content-Type", "application/octet-stream")
	if cfg.username != "" {
		req.SetBasicAuth(cfg.username, cfg.password)
	}
	resp, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("连接 WebDAV 服务器失败：%w", err)
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, resp.Body)
	switch resp.StatusCode {
	case http.StatusOK, http.StatusCreated, http.StatusNoContent:
		return nil
	case http.StatusMethodNotAllowed:
		// 405 = 伺服器拒寫（例如 PikPak 掛載）：回信號等上層
		// 轉 AList API，唔好直接報錯。
		return errWebdavNeedsAlist
	case http.StatusUnauthorized, http.StatusForbidden:
		return fmt.Errorf("WebDAV 服务器拒绝访问（%d），请检查用户名和密码", resp.StatusCode)
	case http.StatusConflict:
		return errors.New("WebDAV 目标文件夹不存在，请检查预设上传路径")
	default:
		return fmt.Errorf("WebDAV 上传失败：HTTP %d", resp.StatusCode)
	}
}
