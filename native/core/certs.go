package core

import (
	"crypto/x509"
	_ "embed"
	"sync"
)

// 舊裝置（例如 Android 7 平板）系統 CA 根憑證庫太舊，驗唔到
// GitHub／同步伺服器而家用嘅憑證鏈。內置一份 Mozilla CA 根憑證包
// （cacert.pem，來源 curl.se），疊加喺系統根庫之上使用；
// 系統根庫讀取失敗時就淨用內置包。

//go:embed cacert.pem
var bundledCACerts []byte

var (
	bundledRootCAsOnce sync.Once
	bundledRootCAsPool *x509.CertPool
)

// bundledRootCAs 回傳「系統根庫 + 內置 Mozilla 根包」合併嘅 CertPool。
func bundledRootCAs() *x509.CertPool {
	bundledRootCAsOnce.Do(func() {
		pool, err := x509.SystemCertPool()
		if err != nil || pool == nil {
			pool = x509.NewCertPool()
		}
		pool.AppendCertsFromPEM(bundledCACerts)
		bundledRootCAsPool = pool
	})
	return bundledRootCAsPool
}
