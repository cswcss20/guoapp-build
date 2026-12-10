package core

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path"
	"strings"
)

// AList / OpenList 上傳 fallback：WebDAV PUT 行唔到嗰陣（例如
// PikPak 掛載回 405），改行網頁上傳同一條路。AList 同 OpenList
// 係近乎相同嘅分叉，共用呢套 API。
//
// 流程（對照 AList main server/handles/fsup.go）：
//   POST /api/auth/login {"username","password"} → data.token
//   POST /api/fs/mkdir {"path": dir}（逐層開，parent 唔存在會失敗）
//   PUT /api/fs/put，File-Path header 係 url-escaped 完整目標路徑，
//     As-Task: false（同步完成：request 完嗰陣 driver 已經傳完，
//     唔使輪詢任務），body 係檔案本身。
// 進度同取消沿用現有上傳器做法：body 經 webdavProgressReader 計
// bytes，ctx 取消即中斷 request。登入失敗（唔係 AList／OpenList、
// 帳號密碼錯、無帳號）就回 errAlistNotAvailable，等上層報返原本
// 嘅 WebDAV 錯誤，唔好報 fallback 嗰個錯。
// 憑證全部嚟自 WebDAV 模組設定（執行時讀），唔會寫入檔案／log。

// errWebdavNeedsAlist：WebDAV 寫入被伺服器拒絕（405），應改行
// AList API。內部信號，唔會直接顯示畀用戶（上層轉返原本嘅
// WebDAV 錯誤字串）。
var errWebdavNeedsAlist = errors.New("webdav write refused, use AList API")

// errAlistNotAvailable：伺服器唔係 AList／OpenList（登入失敗）。
// 上層收到就報返原本嘅 WebDAV 錯誤。
var errAlistNotAvailable = errors.New("server is not AList/OpenList")

// errAlistUnauthorized：token 過期／無效（401），登入一次再試。
var errAlistUnauthorized = errors.New("alist token expired")

type alistAPIResponse struct {
	Code    int             `json:"code"`
	Message string          `json:"message"`
	Data    json.RawMessage `json:"data"`
}

type alistLoginData struct {
	Token string `json:"token"`
}

func alistDecodeResponse(body []byte) (alistAPIResponse, error) {
	var resp alistAPIResponse
	if err := json.Unmarshal(body, &resp); err != nil {
		return resp, err
	}
	return resp, nil
}

// alistReadBody：讀 API 回應（上限 1MB；登入／mkdir／put 回應好細）。
func alistReadBody(resp *http.Response) ([]byte, error) {
	defer resp.Body.Close()
	return io.ReadAll(io.LimitReader(resp.Body, 1<<20))
}

// alistUploader：一次上傳任務入面共用一個 token（懶登入）。
type alistUploader struct {
	client *http.Client
	cfg    webdavUploadConfig
	token  string
}

// login：取 token。任何失敗都當唔係 AList／OpenList（包括連唔到、
// 401、回應無 token），等上層報返原本嘅 WebDAV 錯誤。
func (a *alistUploader) login(ctx context.Context) error {
	if strings.TrimSpace(a.cfg.username) == "" {
		return errAlistNotAvailable
	}
	payload, err := json.Marshal(map[string]string{
		"username": a.cfg.username,
		"password": a.cfg.password,
	})
	if err != nil {
		return errAlistNotAvailable
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost,
		a.cfg.server+"/api/auth/login", bytes.NewReader(payload))
	if err != nil {
		return errAlistNotAvailable
	}
	req.Header.Set("User-Agent", UserAgent)
	req.Header.Set("Content-Type", "application/json")
	resp, err := a.client.Do(req)
	if err != nil {
		return errAlistNotAvailable
	}
	body, err := alistReadBody(resp)
	if err != nil {
		return errAlistNotAvailable
	}
	if resp.StatusCode != http.StatusOK {
		return errAlistNotAvailable
	}
	parsed, err := alistDecodeResponse(body)
	if err != nil || parsed.Code != 200 {
		return errAlistNotAvailable
	}
	var data alistLoginData
	if err := json.Unmarshal(parsed.Data, &data); err != nil || data.Token == "" {
		return errAlistNotAvailable
	}
	a.token = data.Token
	return nil
}

func (a *alistUploader) ensureLoggedIn(ctx context.Context) error {
	if a.token != "" {
		return nil
	}
	return a.login(ctx)
}

// withRelogin：做一次 op；401 就重新登入再試一次。
func (a *alistUploader) withRelogin(ctx context.Context, op func() error) error {
	if err := a.ensureLoggedIn(ctx); err != nil {
		return err
	}
	if err := op(); err == nil {
		return nil
	} else if !errors.Is(err, errAlistUnauthorized) {
		return err
	}
	a.token = ""
	if err := a.login(ctx); err != nil {
		return err
	}
	return op()
}

// alistAPIError：將 AList 回應變做用戶睇得明嘅錯誤（message 截短）。
func alistAPIError(what string, resp alistAPIResponse) error {
	msg := strings.TrimSpace(resp.Message)
	if len(msg) > 200 {
		msg = msg[:200]
	}
	if msg == "" {
		return fmt.Errorf("%s失敗（HTTP %d）", what, resp.Code)
	}
	return fmt.Errorf("%s失敗：%s", what, msg)
}

// mkdir：開一層 folder。已存在當成功（message 有 "exist"）。
func (a *alistUploader) mkdir(ctx context.Context, dir string) error {
	return a.withRelogin(ctx, func() error {
		payload, err := json.Marshal(map[string]string{"path": dir})
		if err != nil {
			return err
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodPost,
			a.cfg.server+"/api/fs/mkdir", bytes.NewReader(payload))
		if err != nil {
			return err
		}
		req.Header.Set("User-Agent", UserAgent)
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", a.token)
		resp, err := a.client.Do(req)
		if err != nil {
			return fmt.Errorf("连接 AList 服务器失败：%w", err)
		}
		if resp.StatusCode == http.StatusUnauthorized {
			_, _ = alistReadBody(resp)
			return errAlistUnauthorized
		}
		body, err := alistReadBody(resp)
		if err != nil {
			return fmt.Errorf("读取 AList 回应失败：%w", err)
		}
		if resp.StatusCode != http.StatusOK {
			return fmt.Errorf("AList 建立文件夹失败：HTTP %d", resp.StatusCode)
		}
		parsed, err := alistDecodeResponse(body)
		if err != nil {
			// 回應唔係 JSON：HTTP 200 就當成功（容錯舊版／分叉）。
			return nil
		}
		if parsed.Code == 200 {
			return nil
		}
		if strings.Contains(strings.ToLower(parsed.Message), "exist") {
			return nil
		}
		return alistAPIError("AList 建立文件夹", parsed)
	})
}

// ensureDir：由根逐層 mkdir（同 webdavEnsureDir 一樣走法）。
func (a *alistUploader) ensureDir(ctx context.Context, dir string) error {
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
		if err := a.mkdir(ctx, current); err != nil {
			return err
		}
	}
	return nil
}

// putFile：PUT /api/fs/put 傳一個檔。As-Task: false，request 完
// 嗰陣 driver 已經傳完，唔使輪詢任務；進度經 body reader 計。
func (a *alistUploader) putFile(ctx context.Context, fileIndex int, file *webdavUploadFile, upload *webdavUpload) error {
	return a.withRelogin(ctx, func() error {
		f, err := openWebDAVUploadFile(file)
		if err != nil {
			return err
		}
		defer f.Close()
		size, err := webdavUploadFileSize(f)
		if err != nil {
			return err
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodPut,
			a.cfg.server+"/api/fs/put",
			&webdavProgressReader{reader: f, upload: upload, fileIndex: fileIndex})
		if err != nil {
			return err
		}
		req.ContentLength = size
		req.Header.Set("User-Agent", UserAgent)
		req.Header.Set("Content-Type", "application/octet-stream")
		// File-Path 係完整目標路徑（url-escaped；中文檔名都要編碼，
		// 否則 header 唔係合法 ASCII）。
		req.Header.Set("File-Path", webdavEncodePath(file.remotePath))
		req.Header.Set("As-Task", "false")
		req.Header.Set("Authorization", a.token)
		resp, err := a.client.Do(req)
		if err != nil {
			return fmt.Errorf("连接 AList 服务器失败：%w", err)
		}
		if resp.StatusCode == http.StatusUnauthorized {
			_, _ = alistReadBody(resp)
			return errAlistUnauthorized
		}
		body, err := alistReadBody(resp)
		if err != nil {
			return fmt.Errorf("读取 AList 回应失败：%w", err)
		}
		if resp.StatusCode != http.StatusOK {
			return fmt.Errorf("AList 上传失败：HTTP %d", resp.StatusCode)
		}
		parsed, err := alistDecodeResponse(body)
		if err != nil {
			// 回應唔係 JSON：HTTP 200 就當成功（容錯舊版／分叉）。
			return nil
		}
		if parsed.Code == 200 {
			return nil
		}
		return alistAPIError("AList 上传", parsed)
	})
}

// openWebDAVUploadFile：開本地檔（同 webdavPutFile 一樣檢查）。
func openWebDAVUploadFile(file *webdavUploadFile) (*os.File, error) {
	f, err := os.Open(file.localPath)
	if err != nil {
		return nil, errors.New("本地文件无法读取，请重新下载")
	}
	info, err := f.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 {
		_ = f.Close()
		return nil, errors.New("本地文件缺失或不完整，请重新下载")
	}
	return f, nil
}

// webdavUploadFileSize：取已開檔案嘅大小。
func webdavUploadFileSize(f *os.File) (int64, error) {
	info, err := f.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 {
		return 0, errors.New("本地文件缺失或不完整，请重新下载")
	}
	return info.Size(), nil
}

// alistUploadDir：一次上傳任務全部檔案嘅共同目標文件夾。
func alistUploadDir(upload *webdavUpload) string {
	return path.Dir(upload.files[0].remotePath)
}
