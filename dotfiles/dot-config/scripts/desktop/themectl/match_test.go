package main

import (
	"image"
	"image/color"
	"os"
	"testing"
)

// Synthetic wallpapers with an unambiguous mood. The weights in match.go were
// tuned by eye on real photos; these pin the clear-cut cases so a later
// tweak can't quietly break them. Run: go test ./...

type band struct {
	c     color.RGBA
	share float64 // fraction of the image height
}

func striped(bands ...band) image.Image {
	img := image.NewRGBA(image.Rect(0, 0, 320, 200))
	y := 0
	for i, b := range bands {
		h := int(b.share * 200)
		if i == len(bands)-1 {
			h = 200 - y
		}
		for ; h > 0 && y < 200; h-- {
			for x := range 320 {
				img.SetRGBA(x, y, b.c)
			}
			y++
		}
	}
	return img
}

func rgb(h uint32) color.RGBA {
	return color.RGBA{uint8(h >> 16), uint8(h >> 8), uint8(h), 255}
}

func best(t *testing.T, img image.Image, variant string) string {
	t.Helper()
	themes := loadThemes("../themes")
	if len(themes) == 0 {
		t.Fatal("no themes in ../themes")
	}
	r := Rank(imageSignature(img), themes, variant)
	if len(r) == 0 {
		t.Fatal("empty ranking")
	}
	return r[0].Slug
}

func TestMatch(t *testing.T) {
	cases := []struct {
		name string
		img  image.Image
		want []string // any of these is a good answer
	}{
		{"navy night city", striped(band{rgb(0x050d1f), 0.6}, band{rgb(0x0b2a55), 0.3}, band{rgb(0x3a7bd5), 0.1}),
			[]string{"coolnight", "abyss", "nightfox", "tokyonight", "lapis"}},
		{"desert dunes", striped(band{rgb(0x6fa8dc), 0.35}, band{rgb(0xd9843b), 0.45}, band{rgb(0x8a4a1c), 0.2}),
			[]string{"gruvbox-dark", "gruvbox-material"}},
		{"green forest", striped(band{rgb(0x9cc3e6), 0.2}, band{rgb(0x2f5d2a), 0.5}, band{rgb(0x5f8f3a), 0.3}),
			[]string{"everforest"}},
		{"purple-pink sunset", striped(band{rgb(0x3b2a5c), 0.4}, band{rgb(0x9a5fa8), 0.3}, band{rgb(0xe39ab8), 0.3}),
			[]string{"catppuccin-mocha", "catppuccin-macchiato", "rose-pine"}},
		{"grey concrete", striped(band{rgb(0x2b2b2b), 0.5}, band{rgb(0x6a6a6a), 0.5}),
			[]string{"amoled-mono", "gruvbox-dark", "gruvbox-material"}},
		{"overcast snow", striped(band{rgb(0x9aa7b5), 0.4}, band{rgb(0x56606b), 0.3}, band{rgb(0x7f8c99), 0.3}),
			[]string{"nord", "nordic", "nightfox", "iceberg"}},
	}
	for _, c := range cases {
		got := best(t, c.img, "dark")
		ok := false
		for _, w := range c.want {
			ok = ok || got == w
		}
		if !ok {
			t.Errorf("%s: got %s, want one of %v", c.name, got, c.want)
		}
	}
}

func TestVariantGate(t *testing.T) {
	snow := striped(band{rgb(0xf4f6f8), 0.7}, band{rgb(0xc9d6e3), 0.3})
	if v := MatchVariant(imageSignature(snow), "auto"); v != "light" {
		t.Errorf("bright snow field: auto picked %s themes, want light", v)
	}
	night := striped(band{rgb(0x0a0f1a), 1})
	if v := MatchVariant(imageSignature(night), "auto"); v != "dark" {
		t.Errorf("night sky: auto picked %s themes, want dark", v)
	}
	if got := best(t, snow, "auto"); got != "nord-light" && got != "catppuccin-latte" {
		t.Errorf("bright blue-grey snow: got %s, want a cool light theme", got)
	}
}

func TestThemesValid(t *testing.T) {
	ref, err := loadTheme("../themes/nord.json")
	if err != nil {
		t.Fatal(err)
	}
	entries, _ := os.ReadDir("../themes")
	for _, e := range entries {
		th, err := loadTheme("../themes/" + e.Name())
		if err != nil {
			t.Errorf("%s: %v", e.Name(), err)
			continue
		}
		for k := range ref.Colors {
			if _, ok := th.Colors[k]; !ok {
				t.Errorf("%s: missing %q", e.Name(), k)
			}
		}
		if base, _ := th.Lab("base"); (th.Variant == "light") != (base.L > 0.6) {
			t.Errorf("%s: variant %s but base lightness %.2f", e.Name(), th.Variant, base.L)
		}
	}
}

func TestHexRoundTrip(t *testing.T) {
	for _, h := range []string{"#000000", "#ffffff", "#65b2ff", "#fabd2f", "#2e3440", "#d20f39"} {
		c, _ := HexToLab(h)
		if got := c.LCH().Hex(); got != h {
			t.Errorf("%s -> OKLCH -> %s", h, got)
		}
	}
}
