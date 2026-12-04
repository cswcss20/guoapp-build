package core

// PNG-wrapped HLS 解包（泛用，格式驅動，唔寫死任何模組 id）。
//
// 部分來源將 HLS 清單同分片包喺 PNG 檔入面：自訂 chunk "roUd"
// 嘅 payload 第一個 byte 係 flag，0 = 原始位元組（分片多數係
// MPEG-TS），1 = zlib 壓縮（清單多數係 m3u8 文字）。串流代理
// 偵測到 PNG 簽名 + roUd chunk 就改派 payload，播放器先收到
// 真正嘅 TS／清單而唔係 PNG bytes。偵測唔到或解包失敗一律
// 原樣透傳，行為同之前一致。

import (
	"bytes"
	"compress/zlib"
	"encoding/binary"
	"io"
)

var nativePNGSignature = []byte{0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a}

// nativeUnpackPNGHLS 若 data 係含 roUd chunk 嘅 PNG，回傳解包後
// 嘅 payload 同 true；否則回傳 nil, false。
func nativeUnpackPNGHLS(data []byte) ([]byte, bool) {
	if len(data) < len(nativePNGSignature)+8 || !bytes.HasPrefix(data, nativePNGSignature) {
		return nil, false
	}
	offset := len(nativePNGSignature)
	for offset+8 <= len(data) {
		length := int(binary.BigEndian.Uint32(data[offset : offset+4]))
		chunkType := string(data[offset+4 : offset+8])
		start := offset + 8
		if length < 0 || start+length+4 > len(data) {
			return nil, false
		}
		if chunkType == "roUd" {
			payload := data[start : start+length]
			if len(payload) < 1 {
				return nil, false
			}
			switch payload[0] {
			case 0:
				return payload[1:], true
			case 1:
				reader, err := zlib.NewReader(bytes.NewReader(payload[1:]))
				if err != nil {
					return nil, false
				}
				defer reader.Close()
				out, err := io.ReadAll(io.LimitReader(reader, 64<<20))
				if err != nil {
					return nil, false
				}
				return out, true
			default:
				return nil, false
			}
		}
		offset = start + length + 4
	}
	return nil, false
}
