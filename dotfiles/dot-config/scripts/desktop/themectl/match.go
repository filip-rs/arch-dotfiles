package main

import (
	"bytes"
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	_ "image/gif"
	_ "image/jpeg"
	_ "image/png"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
)

// Auto-match: pick the premade theme whose colours sit closest to the
// wallpaper's.
//
// Both sides are reduced to the same few features:
//   - a hue histogram, each colour weighted by its chroma, so vivid areas
//     count and greys don't (36 bins of 10°, blurred so neighbouring hues
//     still overlap)
//   - saturation: chroma relative to lightness, so a deep navy night shot
//     counts as strongly blue even though dark colours have little chroma
//   - lightness: a dark wallpaper suits a theme with a deep background, a
//     bright snowy one a lighter (Nord-like) background
// For a theme every colour is also weighted by roughly how much of the screen
// it covers (themeArea), so a theme is identified by its background, text and
// accent, not by the syntax colours every theme has a full set of.

const hueBins = 36

// Signature summarises a wallpaper. Cached on disk for images without a
// picker thumbnail, since decoding a full-size photo is the slow part.
type Signature struct {
	Version int              `json:"v"`
	Hue     [hueBins]float64 `json:"hue"`    // chroma-weighted, per sample
	Chroma  float64          `json:"chroma"` // mean chroma
	Sat     float64          `json:"sat"`    // mean saturation (see saturation)
	L       float64          `json:"l"`      // mean lightness
	BaseL   float64          `json:"baseL"`  // themes only: lightness of "base"
	Bright  float64          `json:"bright"` // share of samples with L > 0.75
	Samples int              `json:"samples"`
}

const sigVersion = 2

// saturation is chroma relative to lightness (CIELAB-style s = C/sqrt(C²+L²)),
// floored at a dark grey so near-black noise does not read as vivid.
func saturation(c Lab) float64 {
	ch := c.Chroma()
	l := math.Max(c.L, 0.12)
	return ch / math.Sqrt(ch*ch+l*l)
}

// addHue spreads weight w over the two hue bins nearest to h.
func addHue(hist *[hueBins]float64, h, w float64) {
	x := h/(360.0/hueBins) - 0.5
	i := int(math.Floor(x))
	f := x - float64(i)
	hist[(i+hueBins)%hueBins] += w * (1 - f)
	hist[(i+1+hueBins)%hueBins] += w * f
}

// thumbFor returns the wallpaper picker's thumbnail of img when there is an
// up-to-date one: same colours, a fraction of the pixels to decode.
func thumbFor(img string) string {
	home, _ := os.UserHomeDir()
	thumb := filepath.Join(home, ".cache/wallpaper_picker/thumbs", filepath.Base(img))
	ts, err := os.Stat(thumb)
	if err != nil {
		return ""
	}
	is, err := os.Stat(img)
	if err != nil || ts.ModTime().Before(is.ModTime()) {
		return ""
	}
	return thumb
}

func sigCachePath(img string) string {
	st, err := os.Stat(img)
	if err != nil {
		return ""
	}
	abs, _ := filepath.Abs(img)
	h := sha1.Sum(fmt.Appendf(nil, "%d|%s|%d|%d", sigVersion, abs, st.Size(), st.ModTime().UnixNano()))
	return filepath.Join(cacheDir(), "sig", hex.EncodeToString(h[:10])+".json")
}

// WallpaperSignature analyses img, from its thumbnail or cache when possible.
func WallpaperSignature(img string) (*Signature, error) {
	if t := thumbFor(img); t != "" {
		if s, err := analyse(t); err == nil {
			return s, nil
		}
	}
	cache := sigCachePath(img)
	if cache != "" {
		if data, err := os.ReadFile(cache); err == nil {
			var s Signature
			if json.Unmarshal(data, &s) == nil && s.Version == sigVersion {
				return &s, nil
			}
		}
	}
	s, err := analyse(img)
	if err != nil {
		return nil, err
	}
	if cache != "" {
		_ = os.MkdirAll(filepath.Dir(cache), 0o755)
		if data, err := json.Marshal(s); err == nil {
			_ = os.WriteFile(cache, data, 0o644)
		}
	}
	return s, nil
}

// decodeImage reads JPEG, PNG and GIF itself; anything else (webp, avif...)
// goes through ImageMagick, shrunk on the way since only colours matter.
// Standard library only, so the tool builds offline on any machine with Go.
func decodeImage(path string) (image.Image, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	img, _, err := image.Decode(f)
	f.Close()
	if err == nil {
		return img, nil
	}
	out, merr := exec.Command("magick", path+"[0]", "-resize", "512x512>", "png:-").Output()
	if merr != nil {
		return nil, fmt.Errorf("%s: %w (and magick could not read it either)", filepath.Base(path), err)
	}
	img, _, err = image.Decode(bytes.NewReader(out))
	return img, err
}

func analyse(path string) (*Signature, error) {
	img, err := decodeImage(path)
	if err != nil {
		return nil, err
	}
	s := imageSignature(img)
	if s.Samples == 0 {
		return nil, fmt.Errorf("%s: no pixels", filepath.Base(path))
	}
	return s, nil
}

func imageSignature(img image.Image) *Signature {
	b := img.Bounds()
	// ~64k samples on an even grid is plenty for colour statistics
	step := max(1, int(math.Sqrt(float64(b.Dx()*b.Dy())/65536)))
	s := &Signature{Version: sigVersion}
	sample := func(r, g, bl uint8) {
		c := RGB8ToLab(r, g, bl)
		ch := c.Chroma()
		if ch > 0.02 {
			addHue(&s.Hue, c.Hue(), ch)
		}
		s.Chroma += ch
		s.Sat += saturation(c)
		s.L += c.L
		if c.L > 0.75 {
			s.Bright++
		}
		s.Samples++
	}
	if yc, ok := img.(*image.YCbCr); ok { // JPEG: skip the color.Color interface
		for y := b.Min.Y; y < b.Max.Y; y += step {
			for x := b.Min.X; x < b.Max.X; x += step {
				yi, ci := yc.YOffset(x, y), yc.COffset(x, y)
				sample(color.YCbCrToRGB(yc.Y[yi], yc.Cb[ci], yc.Cr[ci]))
			}
		}
	} else {
		for y := b.Min.Y; y < b.Max.Y; y += step {
			for x := b.Min.X; x < b.Max.X; x += step {
				r, g, bl, a := img.At(x, y).RGBA()
				if a == 0 {
					continue
				}
				sample(uint8(r>>8), uint8(g>>8), uint8(bl>>8))
			}
		}
	}
	if s.Samples == 0 {
		return s
	}
	n := float64(s.Samples)
	for i := range s.Hue {
		s.Hue[i] /= n
	}
	s.Chroma /= n
	s.Sat /= n
	s.L /= n
	s.Bright /= n
	return s
}

// themeArea is roughly how much of the screen each key covers: the
// background family dominates, then text and accent. The syntax hues get a
// sliver: they are the most saturated colours in any theme, so at even 1%
// each the ten of them together outweighed the background tint and smeared
// every theme towards the same rainbow.
var themeArea = map[string]float64{
	"base": 0.30, "mantle": 0.12, "crust": 0.05,
	"surface0": 0.08, "surface1": 0.06, "surface2": 0.03,
	"overlay0": 0.02, "overlay1": 0.02, "overlay2": 0.02,
	"text": 0.07, "subtext0": 0.03, "subtext1": 0.03,
	"accent": 0.10, "selection": 0.02, "border": 0.02,
	"blue": 0.003, "sapphire": 0.003, "teal": 0.003, "green": 0.003, "yellow": 0.003,
	"peach": 0.003, "red": 0.003, "mauve": 0.003, "pink": 0.003, "maroon": 0.003,
}

// ThemeSignature reduces a theme to the same features as a wallpaper.
func ThemeSignature(t *Theme) *Signature {
	s := &Signature{Version: sigVersion}
	total := 0.0
	for key, w := range themeArea {
		c, ok := t.Lab(key)
		if !ok {
			continue
		}
		ch := c.Chroma()
		if ch > 0.01 {
			addHue(&s.Hue, c.Hue(), ch*w)
		}
		s.Chroma += ch * w
		s.Sat += saturation(c) * w
		s.L += c.L * w
		if c.L > 0.75 {
			s.Bright += w
		}
		total += w
	}
	for i := range s.Hue {
		s.Hue[i] /= total
	}
	s.Chroma /= total
	s.Sat /= total
	s.L /= total
	if base, ok := t.Lab("base"); ok {
		s.BaseL = base.L
	}
	s.Bright /= total
	return s
}

// blurred returns the hue histogram smoothed around the circle (Gaussian,
// sigma 20°) and normalised to sum 1; nil when it has no colour at all. The
// blur is what lets a yellow-green forest photo still count as "green" next
// to Everforest's bluer green, while Coolnight (245°) and Tokyo Night (275°)
// stay apart.
func (s *Signature) blurred() []float64 {
	const sigma = 2.0 // bins
	out := make([]float64, hueBins)
	sum := 0.0
	for i := range hueBins {
		for j := range hueBins {
			d := float64(min((i-j+hueBins)%hueBins, (j-i+hueBins)%hueBins))
			out[i] += s.Hue[j] * math.Exp(-d*d/(2*sigma*sigma))
		}
		sum += out[i]
	}
	if sum < 1e-9 {
		return nil
	}
	for i := range out {
		out[i] /= sum
	}
	return out
}

// Score is how far a theme is from the wallpaper; lower is closer.
type Score struct {
	Theme *Theme  `json:"-"`
	Slug  string  `json:"slug"`
	Total float64 `json:"total"`
	Hue   float64 `json:"hue"`   // 0 same hues .. 1 disjoint
	Sat   float64 `json:"sat"`   // saturation mismatch
	Light float64 `json:"light"` // background depth mismatch
}

// Weights of the score terms, tuned by eye over ~40 wallpapers. Hue decides;
// saturation and lightness break ties between themes of similar hue (muted
// Nord vs vivid Coolnight, deep Abyss vs lighter Nordic). They stay small
// because a theme's saturation mostly reflects how tinted its background is:
// weighted heavier, they pushed every green landscape off Everforest (neutral
// background) onto blue-tinted themes. A near-grey wallpaper, where hue says
// nothing, leans on saturation instead (wSatGrey).
const (
	wHue     = 1.0
	wSat     = 0.12
	wSatGrey = 0.30
	wLight   = 1.5
	// Background depth differences smaller than this don't count.
	lightTolerance = 0.04
	// Measured over the wallpapers and themes here, mean saturation spans
	// the same range on both sides (photos 0.01-0.18, themes 0.05-0.23), so
	// they compare directly. Kept as a knob in case that ever drifts.
	satScale = 1.0
)

// idealBaseL is the background lightness a dark theme should have for a
// wallpaper of mean lightness l: about 0.16 (Coolnight, Abyss) for a night
// shot, about 0.31 (Nord) for snow and sky.
func idealBaseL(l float64) float64 {
	return math.Min(math.Max(0.10+0.30*l, 0.15), 0.33)
}

func score(w, t *Signature, variant string) Score {
	var hue, sat, light float64
	wh, th := w.blurred(), t.blurred()
	switch {
	case wh == nil:
		hue = 0 // grey wallpaper: hue says nothing
	case th == nil:
		hue = 1 // grey theme against a colourful wallpaper
	default:
		// Histogram intersection: the shared share of hue. Unlike measures
		// that reward many small overlaps, the dominant hue decides.
		shared := 0.0
		for i := range wh {
			shared += math.Min(wh[i], th[i])
		}
		hue = 1 - shared
	}
	// How much the hue term matters depends on how colourful the wallpaper
	// is: a near-monochrome photo's hue histogram is mostly noise.
	confidence := math.Min(1, w.Sat/0.08)
	hue *= confidence
	sat = math.Abs(math.Log((w.Sat*satScale + 0.01) / (t.Sat + 0.01)))
	// Pure-black (OLED) themes are about the black, not about matching the
	// wallpaper's brightness, so they skip the lightness term.
	// Differences under lightTolerance are noise, not a mismatch.
	if variant == "dark" && t.BaseL > 0.05 {
		light = math.Max(0, math.Abs(t.BaseL-idealBaseL(w.L))-lightTolerance)
	}
	ws := wSat + (1-confidence)*wSatGrey
	return Score{Hue: hue, Sat: sat, Light: light, Total: wHue*hue + ws*sat + wLight*light}
}

// MatchVariant picks which themes compete: "dark", "light", "any", or "auto"
// (light themes only for a clearly bright wallpaper: snow, pastel, paper).
func MatchVariant(sig *Signature, variant string) string {
	if variant != "auto" {
		return variant
	}
	if sig.L > 0.68 && sig.Bright > 0.55 {
		return "light"
	}
	return "dark"
}

// Rank scores the eligible themes, best first.
func Rank(sig *Signature, themes []*Theme, variant string) []Score {
	v := MatchVariant(sig, variant)
	var out []Score
	for _, t := range themes {
		if !t.Match || (v != "any" && t.Variant != v) {
			continue
		}
		sc := score(sig, ThemeSignature(t), t.Variant)
		sc.Theme, sc.Slug = t, t.Slug
		out = append(out, sc)
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].Total < out[j].Total })
	return out
}
