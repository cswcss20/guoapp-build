package core

import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"testing"
)

func mediaTestRequest(t *testing.T, credentials *MediaCredentials) *http.Request {
	t.Helper()
	request, err := http.NewRequest(http.MethodGet, "https://media.example.invalid/video.mp4", nil)
	if err != nil {
		t.Fatal(err)
	}
	mediaRequestHeaders(request, "https://www.example.invalid/watch/1")
	if err := credentials.apply(request); err != nil {
		t.Fatal(err)
	}
	return request
}

func TestMediaCredentialsKeepFetchMetadataByDefault(t *testing.T) {
	request := mediaTestRequest(t, &MediaCredentials{})
	if request.Header.Get("Sec-Fetch-Mode") != "cors" || request.Header.Get("Sec-Fetch-Dest") != "empty" {
		t.Fatalf("默认应保留 Sec-Fetch 头，得到 %v", request.Header)
	}
}

func TestMediaCredentialsOmitFetchMetadata(t *testing.T) {
	var media jsMedia
	if err := json.Unmarshal([]byte(`{"credentials":{"omitFetchMetadata":true}}`), &media); err != nil {
		t.Fatal(err)
	}
	credentials := media.providerMedia().Credentials
	request := mediaTestRequest(t, credentials)
	for _, name := range []string{"Sec-Fetch-Mode", "Sec-Fetch-Dest"} {
		if value, ok := request.Header[name]; ok {
			t.Fatalf("声明 omitFetchMetadata 后不应发送 %s，得到 %q", name, value)
		}
	}
	if !moduleMedia(media.providerMedia()).Credentials.OmitFetchMetadata {
		t.Fatal("回传给模块时丢失 omitFetchMetadata")
	}
}

type timeoutNetError struct{}

func (timeoutNetError) Error() string   { return "i/o timeout" }
func (timeoutNetError) Timeout() bool   { return true }
func (timeoutNetError) Temporary() bool { return true }

func TestIsTransientMediaError(t *testing.T) {
	dnsErr := &net.DNSError{Err: "no such host", Name: "pul-tenm.example.invalid", IsNotFound: true}
	cases := []struct {
		name string
		err  error
		want bool
	}{
		{"dns", dnsErr, true},
		{"wrapped dns", fmt.Errorf("dial: %w", dnsErr), true},
		{"url dns", &url.Error{Op: "Get", URL: "https://pul-tenm.example.invalid/live.m3u8", Err: dnsErr}, true},
		{"timeout", timeoutNetError{}, true},
		{"plain", errors.New("boom"), false},
		{"nil-ish", fmt.Errorf("other: %w", errors.New("x")), false},
	}
	for _, tc := range cases {
		if got := isTransientMediaError(tc.err); got != tc.want {
			t.Fatalf("%s: isTransientMediaError = %v, want %v", tc.name, got, tc.want)
		}
	}
}
