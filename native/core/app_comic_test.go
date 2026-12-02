package core

import (
	"bytes"
	"image"
	"image/color"
	"image/png"
	"os"
	"path/filepath"
	"testing"
)

func rowImage(width, height int) *image.NRGBA {
	img := image.NewNRGBA(image.Rect(0, 0, width, height))
	for y := 0; y < height; y++ {
		for x := 0; x < width; x++ {
			img.SetNRGBA(x, y, color.NRGBA{R: uint8(y * 20), G: uint8(y * 20), B: uint8(y * 20), A: 255})
		}
	}
	return img
}

func rowOrder(img image.Image) []int {
	bounds := img.Bounds()
	order := make([]int, bounds.Dy())
	for y := 0; y < bounds.Dy(); y++ {
		r, _, _, _ := img.At(bounds.Min.X, bounds.Min.Y+y).RGBA()
		order[y] = int(r>>8) / 20
	}
	return order
}

func TestDescrambleBandsWithRemainder(t *testing.T) {
	src := rowImage(4, 10)
	out := descrambleBands(src, 3)
	want := []int{6, 7, 8, 9, 3, 4, 5, 0, 1, 2}
	got := rowOrder(out)
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("row %d: got src row %d, want %d (order %v)", i, got[i], want[i], got)
		}
	}
}

func TestDescrambleBandsEven(t *testing.T) {
	src := rowImage(4, 8)
	out := descrambleBands(src, 4)
	want := []int{6, 7, 4, 5, 2, 3, 0, 1}
	got := rowOrder(out)
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("row %d: got src row %d, want %d (order %v)", i, got[i], want[i], got)
		}
	}
}

func TestDescrambleBandsNoop(t *testing.T) {
	src := rowImage(4, 8)
	if out := descrambleBands(src, 1); out != image.Image(src) {
		t.Fatal("bands=1 should return source unchanged")
	}
	if out := descrambleBands(src, 0); out != image.Image(src) {
		t.Fatal("bands=0 should return source unchanged")
	}
}

func TestExpandLimitedRange(t *testing.T) {
	img := image.NewNRGBA(image.Rect(0, 0, 5, 1))
	values := []uint8{16, 235, 128, 0, 255}
	for x, v := range values {
		img.SetNRGBA(x, 0, color.NRGBA{R: v, G: v, B: v, A: 255})
	}
	expandLimitedRange(img)
	want := []uint8{0, 255, 130, 0, 255}
	for x, w := range want {
		got := img.NRGBAAt(x, 0)
		if got.R != w || got.G != w || got.B != w || got.A != 255 {
			t.Fatalf("pixel %d (in %d): got %+v, want gray %d alpha 255", x, values[x], got, w)
		}
	}
}

func TestProcessComicImagePNG(t *testing.T) {
	var buf bytes.Buffer
	if err := png.Encode(&buf, rowImage(4, 8)); err != nil {
		t.Fatal(err)
	}
	out, width, height, err := processComicImage(buf.Bytes(), 4)
	if err != nil {
		t.Fatal(err)
	}
	if width != 4 || height != 8 {
		t.Fatalf("dimensions %dx%d, want 4x8", width, height)
	}
	if len(out) < 2 || out[0] != 0xff || out[1] != 0xd8 {
		t.Fatal("output is not JPEG")
	}
}

func TestProcessComicImageWebPSample(t *testing.T) {
	data, err := os.ReadFile(filepath.Join("testdata", "test_500001_00001.webp"))
	if err != nil {
		t.Skipf("sample missing: %v", err)
	}
	out, width, height, err := processComicImage(data, 4)
	if err != nil {
		t.Fatal(err)
	}
	if width != 960 || height != 1343 {
		t.Fatalf("dimensions %dx%d, want 960x1343", width, height)
	}
	if len(out) < 2 || out[0] != 0xff || out[1] != 0xd8 {
		t.Fatal("output is not JPEG")
	}
	config, _, err := image.DecodeConfig(bytes.NewReader(out))
	if err != nil {
		t.Fatal(err)
	}
	if config.Width != 960 || config.Height != 1343 {
		t.Fatalf("encoded dimensions %dx%d, want 960x1343", config.Width, config.Height)
	}
}
