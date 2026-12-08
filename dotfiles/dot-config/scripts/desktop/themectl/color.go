package main

import (
	"fmt"
	"math"
	"strconv"
	"strings"
)

// Colour maths in OKLab / OKLCH (https://bottosson.github.io/posts/oklab/):
// perceptually even, so distances and lightness steps mean the same thing
// across hues. Everything in this tool that compares or derives colours goes
// through here.

// Lab is an OKLab colour: L in 0..1, A/B roughly -0.4..0.4.
type Lab struct{ L, A, B float64 }

// Chroma is the colourfulness, 0 for greys.
func (c Lab) Chroma() float64 { return math.Hypot(c.A, c.B) }

// Hue in degrees, 0..360. Meaningless for greys (chroma ~0).
func (c Lab) Hue() float64 {
	h := math.Atan2(c.B, c.A) * 180 / math.Pi
	if h < 0 {
		h += 360
	}
	return h
}

func srgbToLinear(c float64) float64 {
	if c <= 0.04045 {
		return c / 12.92
	}
	return math.Pow((c+0.055)/1.055, 2.4)
}

func linearToSrgb(c float64) float64 {
	if c <= 0.0031308 {
		return 12.92 * c
	}
	return 1.055*math.Pow(c, 1/2.4) - 0.055
}

// linear8 maps an 8-bit sRGB channel to linear light; image sampling uses it
// so the hot loop never calls math.Pow.
var linear8 = func() (t [256]float64) {
	for i := range t {
		t[i] = srgbToLinear(float64(i) / 255)
	}
	return
}()

func linearToLab(r, g, b float64) Lab {
	l := math.Cbrt(0.4122214708*r + 0.5363325363*g + 0.0514459929*b)
	m := math.Cbrt(0.2119034982*r + 0.6806995451*g + 0.1073969566*b)
	s := math.Cbrt(0.0883024619*r + 0.2817188376*g + 0.6299787005*b)
	return Lab{
		0.2104542553*l + 0.7936177850*m - 0.0040720468*s,
		1.9779984951*l - 2.4285922050*m + 0.4505937099*s,
		0.0259040371*l + 0.7827717662*m - 0.8086757660*s,
	}
}

// RGB8ToLab converts an 8-bit sRGB pixel.
func RGB8ToLab(r, g, b uint8) Lab {
	return linearToLab(linear8[r], linear8[g], linear8[b])
}

// parseHex reads "#rrggbb" (case-insensitive) into 8-bit channels.
func parseHex(h string) (r, g, b uint8, err error) {
	s := strings.TrimPrefix(strings.TrimSpace(h), "#")
	if len(s) != 6 {
		return 0, 0, 0, fmt.Errorf("not a #rrggbb colour: %q", h)
	}
	v, err := strconv.ParseUint(s, 16, 32)
	if err != nil {
		return 0, 0, 0, fmt.Errorf("not a #rrggbb colour: %q", h)
	}
	return uint8(v >> 16), uint8(v >> 8), uint8(v), nil
}

// HexToLab converts "#rrggbb" to OKLab.
func HexToLab(h string) (Lab, error) {
	r, g, b, err := parseHex(h)
	if err != nil {
		return Lab{}, err
	}
	return RGB8ToLab(r, g, b), nil
}

// LCH is OKLCH: lightness, chroma, hue in degrees.
type LCH struct{ L, C, H float64 }

func (c Lab) LCH() LCH { return LCH{c.L, c.Chroma(), c.Hue()} }

// lchToLinear returns linear sRGB, possibly out of 0..1 when the colour is
// outside the sRGB gamut.
func lchToLinear(c LCH) (r, g, b float64) {
	a := c.C * math.Cos(c.H*math.Pi/180)
	bb := c.C * math.Sin(c.H*math.Pi/180)
	l := c.L + 0.3963377774*a + 0.2158037573*bb
	m := c.L - 0.1055613458*a - 0.0638541728*bb
	s := c.L - 0.0894841775*a - 1.2914855480*bb
	l, m, s = l*l*l, m*m*m, s*s*s
	return 4.0767416621*l - 3.3077115913*m + 0.2309699292*s,
		-1.2684380046*l + 2.6097574011*m - 0.3413193965*s,
		-0.0041960863*l - 0.7034186147*m + 1.7076147010*s
}

// Hex renders an OKLCH colour as "#rrggbb". Lightness is clamped, and chroma
// is reduced in 5% steps until the colour fits in sRGB, so hue and lightness
// survive and only saturation gives way.
func (c LCH) Hex() string {
	c.L = math.Min(math.Max(c.L, 0), 1)
	var r, g, b float64
	for {
		r, g, b = lchToLinear(c)
		in := func(v float64) bool { return v >= -1e-4 && v <= 1+1e-4 }
		if (in(r) && in(g) && in(b)) || c.C < 1e-3 {
			break
		}
		c.C *= 0.95
	}
	ch := func(v float64) int {
		v = linearToSrgb(math.Max(v, 0))
		return int(math.RoundToEven(math.Min(math.Max(v, 0), 1) * 255))
	}
	return fmt.Sprintf("#%02x%02x%02x", ch(r), ch(g), ch(b))
}

// HueDiff is the signed shortest angle from a to b, in -180..180.
func HueDiff(a, b float64) float64 {
	return math.Mod(b-a+540, 360) - 180
}
