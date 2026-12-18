package nengine

import "core:fmt"
import "core:strconv"
import "core:strings"

// The comments a picture's file holds, kept so that a save writes them back
// where they stood. A hand-drawn picture carries its notes in comments (who
// stands where, which clue, how it was cut), and a tool that saves it through
// the loader must not lose them.
//
// A note is the comment and blank lines above one line of the file, and the
// comment at that line's end, kept by the line it belongs to: its anchor,
// `size`, `pal X`, `frame 2`, `part walk`. The writer puts each back above
// its line. A note whose line is gone (a legend no longer used, a frame
// removed) is written at the end of the file, so nothing is lost. In a
// sprite or a character the lines past a frame's last row are read as
// comments too: that is where a character's notes on its next pose stand.
Picture_Note :: struct {
	anchor: string, // the line it belongs to; "" for the end of the file
	above:  string, // the comment and blank lines above it, each ending "\n"
	after:  string, // the comment at the end of its line, from the `#`; "" for none
}

picture_notes_destroy :: proc(notes: ^[dynamic]Picture_Note) {
	for n in notes {
		delete(n.anchor)
		delete(n.above)
		delete(n.after)
	}
	delete(notes^)
	notes^ = nil
}

picture_notes_clone :: proc(notes: []Picture_Note) -> [dynamic]Picture_Note {
	out := make([dynamic]Picture_Note)
	for n in notes do append(&out, Picture_Note{strings.clone(n.anchor), strings.clone(n.above), strings.clone(n.after)})
	return out
}

// While a file is read: the lines held until the line they stand above.
Notes_Reader :: struct {
	out:     ^[dynamic]Picture_Note,
	pending: strings.Builder,
}

notes_reader :: proc(out: ^[dynamic]Picture_Note) -> Notes_Reader {
	return {out = out, pending = strings.builder_make(context.temp_allocator)}
}

// A comment or blank line, exactly as written.
notes_hold :: proc(r: ^Notes_Reader, line: string) {
	strings.write_string(&r.pending, strings.trim_right(line, "\r"))
	strings.write_byte(&r.pending, '\n')
}

// The line `anchor` was read, with `after` at its end: the lines held go above it.
notes_attach :: proc(r: ^Notes_Reader, anchor, after: string) {
	above := strings.to_string(r.pending)
	if above == "" && after == "" do return
	append(r.out, Picture_Note{strings.clone(anchor), strings.clone(above), strings.clone(after)})
	strings.builder_reset(&r.pending)
}

// The end of the file: what is still held belongs there.
notes_finish :: proc(r: ^Notes_Reader) {
	notes_attach(r, "", "")
}

// The comment at the end of a line: from the first word after the first
// `keep` words that starts with `#`, the words joined by one space. "" for none.
line_comment :: proc(raw: string, keep: int) -> string {
	words := strings.fields(raw, context.temp_allocator)
	for i in keep ..< len(words) {
		if strings.has_prefix(words[i], "#") {
			joined, _ := strings.join(words[i:], " ", context.temp_allocator)
			return joined
		}
	}
	return ""
}

// A line with its trailing comment cut off, as the line's reader must see it:
// what is kept as a note is never read again as words or fields (a ramp
// would gain a tone, a `# hold=4 later` would hold four ticks). The comment
// starts as line_comment finds it.
line_body :: proc(raw: string, keep: int) -> string {
	i, n := 0, 0
	for i < len(raw) {
		for i < len(raw) && (raw[i] == ' ' || raw[i] == '\t') do i += 1
		if i >= len(raw) do break
		if n >= keep && raw[i] == '#' do return strings.trim_space(raw[:i])
		for i < len(raw) && raw[i] != ' ' && raw[i] != '\t' do i += 1
		n += 1
	}
	return raw
}

// How many words of a line come before its comment can start: a `size` has
// two numbers, every other keyword one word. A `pal` line has its own rule
// (legend_comment), since its `#` may be a key or a separator.
line_keep :: proc(raw: string) -> int {
	return 3 if strings.has_prefix(raw, "size ") || strings.has_prefix(raw, "size\t") else 2
}

// The comment at the end of a `pal` line: after the key, a lone `#` used as
// a separator (`pal o # 86,42,30,255`), and the colour.
legend_comment :: proc(raw: string) -> string {
	words := strings.fields(raw, context.temp_allocator)
	keep := 3
	if len(words) > 2 && words[2] == "#" do keep = 4
	return line_comment(raw, keep)
}

// A frame removed: its note goes with it to the end of the file (the frame
// is gone, the words are kept), and the notes of the frames after it move
// down one, so each note stays above the drawing it was written for.
// `prefix` is the anchor's start: "frame " in a sprite, "frame <part> " in
// a character.
notes_frame_removed :: proc(notes: ^[dynamic]Picture_Note, prefix: string, removed: int) {
	for &n in notes {
		if !strings.has_prefix(n.anchor, prefix) do continue
		k, read := strconv.parse_int(n.anchor[len(prefix):])
		if !read || k < removed do continue
		renamed := fmt.aprintf("%v%v", prefix, k - 1) if k > removed else fmt.aprintf("removed %v%v", prefix, k)
		delete(n.anchor)
		n.anchor = renamed
	}
}

// While a file is written: which notes are out.
Notes_Writer :: struct {
	notes: []Picture_Note,
	used:  []bool,
}

notes_writer :: proc(notes: []Picture_Note) -> Notes_Writer {
	return {notes = notes, used = make([]bool, len(notes), context.temp_allocator)}
}

// Writes the lines that stood above `anchor`'s line, and gives the comment
// for its end ("" for none). The caller writes the line, then line_end.
notes_above :: proc(w: ^Notes_Writer, b: ^strings.Builder, anchor: string) -> (after: string) {
	for n, i in w.notes {
		if w.used[i] || n.anchor != anchor || anchor == "" do continue
		w.used[i] = true
		strings.write_string(b, n.above)
		return n.after
	}
	return ""
}

// Ends a line: its comment, if any, and the newline.
line_end :: proc(b: ^strings.Builder, after: string) {
	if after != "" {
		strings.write_byte(b, ' ')
		strings.write_string(b, after)
	}
	strings.write_byte(b, '\n')
}

// Everything not yet written, at the end of the file: the notes whose line
// is gone, in the order they were read, then the file's own last lines.
notes_rest :: proc(w: ^Notes_Writer, b: ^strings.Builder) {
	for n, i in w.notes {
		if w.used[i] || n.anchor == "" do continue
		w.used[i] = true
		strings.write_string(b, n.above)
		if n.after != "" do fmt.sbprintf(b, "%v\n", n.after)
	}
	for n, i in w.notes {
		if w.used[i] do continue
		w.used[i] = true
		strings.write_string(b, n.above)
	}
}
