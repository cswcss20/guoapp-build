package core

import (
	"reflect"
	"testing"
)

func TestNativeBadgesCleansModuleBadges(t *testing.T) {
	got := NativeBadges([]string{" 中文字幕 ", "", "中文字幕", "无码流出", "  ", "英语字幕", "高清", "多余"})
	want := []string{"中文字幕", "无码流出", "英语字幕", "高清"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("NativeBadges = %v, want %v", got, want)
	}
	if got := NativeBadges(nil); len(got) != 0 {
		t.Fatalf("NativeBadges(nil) = %v, want empty", got)
	}
}

func TestNativeNormalizePassesBadges(t *testing.T) {
	drama := Drama{ID: "missav:abc-123", Title: "Test", Badges: []string{"中文字幕", "无码流出"}}
	got := NativeNormalize(drama)
	if !reflect.DeepEqual(got.Badges, []string{"中文字幕", "无码流出"}) {
		t.Fatalf("NativeNormalize Badges = %v", got.Badges)
	}
}
