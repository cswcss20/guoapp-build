package core

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

// Python cryptography AESGCM 產生的 fixture（key = 0..31，nonce =
// 0..11，明文 = {"id":"fixture"}\n）：證明伺服器同核心的 HENC1
// 格式互通。
const (
	fixtureKeyB64   = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="
	fixtureEncB64   = "SEVOQzEAAQIDBAUGBwgJCgs8IL9/59/gfeQ54/7DjFoQiUk4DLaLIJ8GhoTKIbrSwNU="
	fixturePlainB64 = "eyJpZCI6ImZpeHR1cmUifQo="
)

func encryptForTest(t *testing.T, key, plain []byte) []byte {
	t.Helper()
	block, err := aes.NewCipher(key)
	if err != nil {
		t.Fatal(err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		t.Fatal(err)
	}
	nonce := make([]byte, moduleCipherNonceBytes)
	if _, err := rand.Read(nonce); err != nil {
		t.Fatal(err)
	}
	out := append([]byte(moduleCipherMagic), nonce...)
	return gcm.Seal(out, nonce, plain, nil)
}

func TestDecryptModuleFilePythonFixture(t *testing.T) {
	t.Cleanup(func() { _ = setModuleKey("") })
	enc, err := base64.StdEncoding.DecodeString(fixtureEncB64)
	if err != nil {
		t.Fatal(err)
	}
	want, err := base64.StdEncoding.DecodeString(fixturePlainB64)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := decryptModuleFile(enc); !errors.Is(err, errModuleKeyMissing) {
		t.Fatalf("no key error = %v", err)
	}
	if err := setModuleKey(base64.StdEncoding.EncodeToString(make([]byte, 32))); err != nil {
		t.Fatal(err)
	}
	if _, err := decryptModuleFile(enc); !errors.Is(err, errModuleDecryptFailed) {
		t.Fatalf("wrong key error = %v", err)
	}
	if err := setModuleKey(fixtureKeyB64); err != nil {
		t.Fatal(err)
	}
	got, err := decryptModuleFile(enc)
	if err != nil || !bytes.Equal(got, want) {
		t.Fatalf("decrypt = %q, %v", got, err)
	}
	if plain, err := decryptModuleFile(want); err != nil || !bytes.Equal(plain, want) {
		t.Fatalf("plaintext passthrough = %q, %v", plain, err)
	}
	if err := setModuleKey("not-base64!"); err == nil {
		t.Fatal("invalid key accepted")
	}
}

func TestEncryptedModuleInstallFlow(t *testing.T) {
	t.Cleanup(func() { _ = setModuleKey("") })
	example := filepath.Join("..", "module_example", "jsexample")
	manifest, err := os.ReadFile(filepath.Join(example, moduleManifest))
	if err != nil {
		t.Fatal(err)
	}
	code, err := os.ReadFile(filepath.Join(example, moduleEntry))
	if err != nil {
		t.Fatal(err)
	}
	key := make([]byte, 32)
	if _, err := rand.Read(key); err != nil {
		t.Fatal(err)
	}
	encManifest := encryptForTest(t, key, manifest)
	encCode := encryptForTest(t, key, code)

	var buffer bytes.Buffer
	archive := zip.NewWriter(&buffer)
	for name, content := range map[string][]byte{moduleManifest: encManifest, moduleEntry: encCode} {
		writer, err := archive.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := writer.Write(content); err != nil {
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

	engine := &nativeEngine{downloader: &Downloader{cfg: Config{dataDir: t.TempDir()}}, cacheDirectory: t.TempDir()}
	ctx := context.Background()
	t.Cleanup(func() {
		_, _ = engine.uninstallModule("jsexample")
	})

	if _, err := engine.prepareModule(ctx, file, "", "", false); !errors.Is(err, errModuleKeyMissing) {
		t.Fatalf("prepare without key error = %v", err)
	}
	other := make([]byte, 32)
	if _, err := rand.Read(other); err != nil {
		t.Fatal(err)
	}
	if err := setModuleKey(base64.StdEncoding.EncodeToString(other)); err != nil {
		t.Fatal(err)
	}
	if _, err := engine.prepareModule(ctx, file, "", "", false); !errors.Is(err, errModuleDecryptFailed) {
		t.Fatalf("prepare with wrong-account key error = %v", err)
	}
	if err := setModuleKey(base64.StdEncoding.EncodeToString(key)); err != nil {
		t.Fatal(err)
	}
	info, err := engine.prepareModule(ctx, file, "", "", false)
	if err != nil || !info.Encrypted || info.ID != "jsexample" {
		t.Fatalf("prepare = %+v, %v", info, err)
	}
	if _, err := engine.installModule(info.Token, ""); err != nil {
		t.Fatal(err)
	}
	// 落盤檔案必須仍然是密文。
	onDisk, err := os.ReadFile(filepath.Join(engine.downloader.moduleRoot(), "jsexample", moduleEntry))
	if err != nil || !isEncryptedModuleFile(onDisk) || bytes.Equal(onDisk, code) {
		t.Fatalf("installed entry on disk = %v, encrypted=%v", err, isEncryptedModuleFile(onDisk))
	}
	items, err := engine.modules()
	if err != nil || len(items) != 1 || !items[0].Encrypted || items[0].Error != "" {
		t.Fatalf("modules = %+v, %v", items, err)
	}
	// 清除密鑰（登出）：已安裝加密模組變不可用，但不崩潰。
	if err := setModuleKey(""); err != nil {
		t.Fatal(err)
	}
	items, err = engine.modules()
	if err != nil || len(items) != 1 || !items[0].Encrypted || items[0].Error == "" {
		t.Fatalf("modules without key = %+v, %v", items, err)
	}
}
