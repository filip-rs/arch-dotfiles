package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"strings"
)

// Small file edits theme_apply.sh needs, done here instead of in a python3
// one-off per call (each of those cost ~50 ms of interpreter start-up).

// ---------------------------------------------------------------------------
// qt6ct: point qt6ct at the Palette colour scheme and use the GTK fonts,
// keeping any other settings made in the qt6ct app.
// ---------------------------------------------------------------------------

func cmdQt6ct(args []string) error {
	if len(args) != 4 {
		return fmt.Errorf("usage: themectl qt6ct <qt6ct.conf> <scheme.conf> <gtk font> <gtk mono font>")
	}
	path, scheme, font, mono := args[0], args[1], args[2], args[3]

	old, err := os.ReadFile(path)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	ini := parseINI(string(old))
	ini.set("Appearance", "color_scheme_path", scheme)
	ini.set("Appearance", "custom_palette", "true")
	ini.set("Appearance", "icon_theme", "Palette")
	ini.set("Appearance", "style", "Fusion")
	ini.set("Appearance", "standard_dialogs", "xdgdesktopportal")
	ini.set("Fonts", "general", qfont(font))
	ini.set("Fonts", "fixed", qfont(mono))
	return writeIfChanged(path, []byte(ini.String()))
}

// qfont turns a GTK font spec ("Family Name 11") into QFont::toString() as
// qt6ct stores it.
func qfont(spec string) string {
	family, size := spec, ""
	if i := strings.LastIndexByte(spec, ' '); i >= 0 {
		family, size = spec[:i], spec[i+1:]
	}
	return `"` + family + "," + size + `,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"`
}

// iniFile edits key=value lines in place, so comments, ordering and keys it
// does not touch survive exactly as qt6ct (or the user) wrote them.
type iniFile struct{ lines []string }

func parseINI(s string) *iniFile {
	s = strings.TrimRight(s, "\n")
	if s == "" {
		return &iniFile{}
	}
	return &iniFile{lines: strings.Split(s, "\n")}
}

// section returns the line range [start, end) of the section's body, or -1.
func (f *iniFile) section(name string) (start, end int) {
	start = -1
	for i, l := range f.lines {
		t := strings.TrimSpace(l)
		if strings.HasPrefix(t, "[") && strings.HasSuffix(t, "]") {
			if start >= 0 {
				return start, i
			}
			if t[1:len(t)-1] == name {
				start = i + 1
			}
		}
	}
	return start, len(f.lines)
}

func (f *iniFile) set(section, key, value string) {
	line := key + "=" + value
	start, end := f.section(section)
	if start < 0 {
		if len(f.lines) > 0 {
			f.lines = append(f.lines, "")
		}
		f.lines = append(f.lines, "["+section+"]", line)
		return
	}
	last := start - 1 // last non-blank line of the section
	for i := start; i < end; i++ {
		t := strings.TrimSpace(f.lines[i])
		if t == "" {
			continue
		}
		last = i
		if k, _, ok := strings.Cut(t, "="); ok && strings.TrimSpace(k) == key {
			f.lines[i] = line
			return
		}
	}
	f.lines = append(f.lines[:last+1], append([]string{line}, f.lines[last+1:]...)...)
}

func (f *iniFile) String() string { return strings.Join(f.lines, "\n") + "\n" }

func writeIfChanged(path string, data []byte) error {
	if old, err := os.ReadFile(path); err == nil && bytes.Equal(old, data) {
		return nil
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// ---------------------------------------------------------------------------
// flatten: matugen 4.0 templates can emit {"color": "#rrggbb", ...} objects
// where a plain "#rrggbb" string is expected. Collapse them, keeping key order
// so the file stays readable. Leaves the file alone when nothing is nested.
// ---------------------------------------------------------------------------

func cmdFlatten(args []string) error {
	if len(args) != 1 {
		return fmt.Errorf("usage: themectl flatten <file.json>")
	}
	data, err := os.ReadFile(args[0])
	if err != nil {
		return err
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	v, err := decodeOrdered(dec)
	if err != nil {
		return fmt.Errorf("%s: %w", args[0], err)
	}
	flat, changed := flattenColors(v)
	if !changed {
		return nil
	}
	var buf bytes.Buffer
	writeOrdered(&buf, flat, "")
	buf.WriteByte('\n')
	return writeIfChanged(args[0], buf.Bytes())
}

type ordered struct {
	keys []string
	vals []any
}

func decodeOrdered(dec *json.Decoder) (any, error) {
	tok, err := dec.Token()
	if err != nil {
		return nil, err
	}
	d, ok := tok.(json.Delim)
	if !ok {
		return tok, nil
	}
	switch d {
	case '{':
		o := &ordered{}
		for dec.More() {
			k, err := dec.Token()
			if err != nil {
				return nil, err
			}
			v, err := decodeOrdered(dec)
			if err != nil {
				return nil, err
			}
			o.keys = append(o.keys, k.(string))
			o.vals = append(o.vals, v)
		}
		_, err = dec.Token()
		return o, err
	case '[':
		var a []any
		for dec.More() {
			v, err := decodeOrdered(dec)
			if err != nil {
				return nil, err
			}
			a = append(a, v)
		}
		_, err = dec.Token()
		return a, err
	}
	return nil, fmt.Errorf("unexpected %v", d)
}

func flattenColors(v any) (any, bool) {
	switch t := v.(type) {
	case *ordered:
		for i, k := range t.keys {
			if s, ok := t.vals[i].(string); ok && k == "color" {
				return s, true
			}
		}
		changed := false
		for i := range t.vals {
			var c bool
			t.vals[i], c = flattenColors(t.vals[i])
			changed = changed || c
		}
		return t, changed
	case []any:
		changed := false
		for i := range t {
			var c bool
			t[i], c = flattenColors(t[i])
			changed = changed || c
		}
		return t, changed
	}
	return v, false
}

func writeOrdered(buf *bytes.Buffer, v any, indent string) {
	switch t := v.(type) {
	case *ordered:
		if len(t.keys) == 0 {
			buf.WriteString("{}")
			return
		}
		buf.WriteString("{\n")
		for i, k := range t.keys {
			kb, _ := json.Marshal(k)
			buf.WriteString(indent + "  ")
			buf.Write(kb)
			buf.WriteString(": ")
			writeOrdered(buf, t.vals[i], indent+"  ")
			if i < len(t.keys)-1 {
				buf.WriteByte(',')
			}
			buf.WriteByte('\n')
		}
		buf.WriteString(indent + "}")
	case []any:
		if len(t) == 0 {
			buf.WriteString("[]")
			return
		}
		buf.WriteString("[\n")
		for i, e := range t {
			buf.WriteString(indent + "  ")
			writeOrdered(buf, e, indent+"  ")
			if i < len(t)-1 {
				buf.WriteByte(',')
			}
			buf.WriteByte('\n')
		}
		buf.WriteString(indent + "]")
	default:
		b, _ := json.Marshal(t)
		buf.Write(b)
	}
}
