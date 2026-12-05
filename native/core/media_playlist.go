package core

import (
	"math"

	"strconv"
	"strings"
	"time"
)

// isLiveMediaPlaylist 判斷 raw 是否直播（滑動窗口）媒體播放列表：
// 沒有 ENDLIST 且不是主播放列表。這類列表絕不能以一次性快照
// 形式提供給播放器——播放器會定期重抓以取得新分片，凍結副本
// 播完其中幾段便會停止。
func isLiveMediaPlaylist(raw string) bool {
	return !strings.Contains(raw, "#EXT-X-ENDLIST") && !strings.Contains(raw, "#EXT-X-STREAM-INF")
}

func M3u8Duration(raw string) time.Duration {
	var total time.Duration
	for _, line := range strings.Split(raw, "\n") {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "#EXTINF:") {
			continue
		}
		value := strings.TrimSpace(strings.TrimPrefix(line, "#EXTINF:"))
		if comma := strings.IndexByte(value, ','); comma >= 0 {
			value = value[:comma]
		}
		seconds, err := strconv.ParseFloat(strings.TrimSpace(value), 64)
		if err != nil || seconds < 0 || math.IsNaN(seconds) || math.IsInf(seconds, 0) {
			continue
		}
		total += time.Duration(seconds * float64(time.Second))
	}
	return total
}
