package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// Theme is one palette file from scripts/desktop/themes/<slug>.json.
type Theme struct {
	Slug    string            `json:"slug"`
	Name    string            `json:"name"`
	Author  string            `json:"author"`
	Variant string            `json:"variant"` // "dark" or "light"
	Match   bool              `json:"match"`   // eligible for auto-match
	Colors  map[string]string `json:"colors"`  // every "#rrggbb" key in the file
}

func (t *Theme) Lab(key string) (Lab, bool) {
	h, ok := t.Colors[key]
	if !ok {
		return Lab{}, false
	}
	c, err := HexToLab(h)
	return c, err == nil
}

func loadTheme(path string) (*Theme, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var raw map[string]json.RawMessage
	if err := json.Unmarshal(data, &raw); err != nil {
		return nil, fmt.Errorf("%s: %w", filepath.Base(path), err)
	}
	t := &Theme{
		Slug:   strings.TrimSuffix(filepath.Base(path), ".json"),
		Match:  true,
		Colors: map[string]string{},
	}
	var meta struct {
		Name, Author, Variant string
		Match                 *bool
	}
	if m, ok := raw["_meta"]; ok {
		_ = json.Unmarshal(m, &meta)
	}
	for k, v := range raw {
		var s string
		if json.Unmarshal(v, &s) == nil && strings.HasPrefix(s, "#") && len(s) == 7 {
			t.Colors[k] = strings.ToLower(s)
		}
	}
	if _, ok := t.Colors["base"]; !ok {
		return nil, fmt.Errorf("%s: no \"base\" colour", filepath.Base(path))
	}
	t.Name, t.Author = meta.Name, meta.Author
	if t.Name == "" {
		t.Name = t.Slug
	}
	t.Variant = meta.Variant
	if t.Variant != "dark" && t.Variant != "light" {
		t.Variant = "dark"
		if base, _ := t.Lab("base"); base.L > 0.6 {
			t.Variant = "light"
		}
	}
	if meta.Match != nil {
		t.Match = *meta.Match
	}
	return t, nil
}

// loadThemes reads every theme in dir: dark ones first, then light, each
// alphabetical, so families (Catppuccin, Gruvbox, Nord...) sit together.
// A broken file is reported and skipped rather than hiding all the others.
func loadThemes(dir string) []*Theme {
	files, _ := filepath.Glob(filepath.Join(dir, "*.json"))
	var out []*Theme
	for _, f := range files {
		t, err := loadTheme(f)
		if err != nil {
			fmt.Fprintln(os.Stderr, "themectl:", err)
			continue
		}
		out = append(out, t)
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].Variant != out[j].Variant {
			return out[i].Variant == "dark"
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out
}
