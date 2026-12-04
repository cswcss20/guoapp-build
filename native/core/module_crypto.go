package core

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"encoding/base64"
	"errors"
	"sync/atomic"
)

// 加密模組派送（+161）：限制級模組檔案經同步伺服器以 AES-256-GCM
// 加密派送，密鑰按帳號派發（GET /store/key）。落盤檔案係密文，
// 核心只喺記憶體解密；檔案抄去其他帳號/裝置解唔開，安裝同載入
// 都會失敗。線格式：HENC1 + 12-byte nonce + ciphertext（GCM tag
// 附尾），同伺服器 cryptography AESGCM 輸出一致。

const moduleCipherMagic = "HENC1"
const moduleCipherNonceBytes = 12
const moduleCipherKeyBytes = 32

var errModuleKeyMissing = errors.New("此模組需要登入帳號後才可使用")
var errModuleDecryptFailed = errors.New("模組解密失敗（可能屬於其他帳號或密鑰已更新），請重新下載")

var moduleKey atomic.Pointer[[]byte]

// setModuleKey 接收 base64 帳號密鑰（空字串 = 清除，登出時用）。
func setModuleKey(encoded string) error {
	if encoded == "" {
		moduleKey.Store(nil)
		return nil
	}
	key, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil || len(key) != moduleCipherKeyBytes {
		return errors.New("模組密鑰無效")
	}
	moduleKey.Store(&key)
	return nil
}

func isEncryptedModuleFile(data []byte) bool {
	return len(data) > len(moduleCipherMagic) &&
		bytes.Equal(data[:len(moduleCipherMagic)], []byte(moduleCipherMagic))
}

// decryptModuleFile 解密 HENC1 檔案；明文原樣返回。密鑰未設定回
// errModuleKeyMissing，解密失敗（錯帳號/密鑰已輪換/檔案損壞）回
// errModuleDecryptFailed。
func decryptModuleFile(data []byte) ([]byte, error) {
	if !isEncryptedModuleFile(data) {
		return data, nil
	}
	key := moduleKey.Load()
	if key == nil {
		return nil, errModuleKeyMissing
	}
	block, err := aes.NewCipher(*key)
	if err != nil {
		return nil, errModuleDecryptFailed
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, errModuleDecryptFailed
	}
	body := data[len(moduleCipherMagic):]
	if len(body) < moduleCipherNonceBytes {
		return nil, errModuleDecryptFailed
	}
	plain, err := gcm.Open(nil, body[:moduleCipherNonceBytes], body[moduleCipherNonceBytes:], nil)
	if err != nil {
		return nil, errModuleDecryptFailed
	}
	return plain, nil
}

// decryptModulePair 逐一解密 manifest 同 code（任一係密文先解）。
func decryptModulePair(manifest, code []byte) ([]byte, []byte, error) {
	plainManifest, err := decryptModuleFile(manifest)
	if err != nil {
		return nil, nil, err
	}
	plainCode, err := decryptModuleFile(code)
	if err != nil {
		return nil, nil, err
	}
	return plainManifest, plainCode, nil
}
