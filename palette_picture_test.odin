package nengine

import "core:strings"
import "core:testing"

// A picture written in RGBA legends, as every picture was before palettes:
// a comment, a ramp, a transparent entry and two slots, one with a comment.
@(private = "file")
OLD_SPRITE :: `# nengine sprite
# a lamp, lit from the left
sprite lamp
size 2 2
frames 1
mode bega
ramp brass 000000 AA5500
pal . 0,0,0,0
pal # 0,0,0,255
pal X 170,85,0,255 # the brass
frame 0
#X
X.
`

@(private = "file")
NEW_SPRITE :: `# nengine sprite
# a lamp, lit from the left
sprite lamp
size 2 2
frames 1
mode bega
ramp brass 000000 AA5500
pal . 0,0,0,0
pal # 0
pal X 6 # the brass
frame 0
#X
X.
`

@(test)
convert_rewrites_only_the_colour_on_each_legend :: proc(t: ^testing.T) {
	out, changed, faults, ok := picture_legends_to_slots(OLD_SPRITE, .Sprite, Limits{}, context.temp_allocator)
	testing.expect(t, ok, strings.join(faults[:], "; ", context.temp_allocator))
	testing.expect_value(t, changed, 2)
	testing.expect_value(t, out, NEW_SPRITE)

	// The same picture loads from both, colour for colour and pixel for pixel.
	a, a_ok := parse_sprite_data(OLD_SPRITE)
	defer sprite_data_destroy(&a)
	b, b_ok := parse_sprite_data(out)
	defer sprite_data_destroy(&b)
	testing.expect(t, a_ok && b_ok)
	testing.expect_value(t, len(b.palette), len(a.palette))
	for e, i in a.palette do testing.expect_value(t, b.palette[i], e)
	testing.expect_value(t, len(b.pixels), len(a.pixels))
	for p, i in a.pixels do testing.expect_value(t, b.pixels[i], p)

	// Converting twice changes nothing.
	again, n, _, again_ok := picture_legends_to_slots(out, .Sprite, Limits{}, context.temp_allocator)
	testing.expect(t, again_ok)
	testing.expect_value(t, n, 0)
	testing.expect_value(t, again, out)
}

@(test)
convert_refuses_a_colour_that_is_not_a_slot :: proc(t: ^testing.T) {
	cases := [?]struct {
		legend, want: string,
	} {
		{"pal o # 86,42,30,255", "line 11: pal o: 86,42,30,255 is not one of the 16 slots"},
		{"pal o 170,85,0,128", "line 11: pal o: 170,85,0,128 is not one of the 16 slots"}, // a slot, translucent
		{"pal o 64", "line 11: pal o: no colour"},
	}
	for c in cases {
		text, _ := strings.replace(OLD_SPRITE, "frame 0", strings.concatenate({c.legend, "\nframe 0"}, context.temp_allocator), 1, context.temp_allocator)
		out, changed, faults, ok := picture_legends_to_slots(text, .Sprite, Limits{}, context.temp_allocator)
		testing.expect(t, !ok, c.legend)
		testing.expect_value(t, out, "")
		testing.expect_value(t, changed, 0)
		testing.expect_value(t, len(faults), 1)
		if len(faults) == 1 do testing.expect(t, strings.has_prefix(faults[0], c.want), faults[0])
	}
}

@(test)
convert_leaves_rows_after_the_header_alone :: proc(t: ^testing.T) {
	// After the first frame every line is pixels, in a sprite: even one that
	// looks like a legend is left as it is.
	text := strings.concatenate({OLD_SPRITE, "pal Q 0,0,0,255\n"}, context.temp_allocator)
	out, changed, _, ok := picture_legends_to_slots(text, .Sprite, Limits{}, context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, changed, 2)
	testing.expect(t, strings.has_suffix(out, "pal Q 0,0,0,255\n"))
}

@(test)
convert_reads_a_characters_legends_too :: proc(t: ^testing.T) {
	old := `# nengine character
character x
size 1 1
mode bega
pal o # 0,0,170,255
part front frames=1
frame 0
o
`
	out, changed, _, ok := picture_legends_to_slots(old, .Character, Limits{}, context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, changed, 1)
	testing.expect(t, strings.contains(out, "pal o # 1\n"), out)
	a, a_ok := parse_character(old)
	defer character_destroy(&a)
	b, b_ok := parse_character(out)
	defer character_destroy(&b)
	testing.expect(t, a_ok && b_ok)
	testing.expect_value(t, b.parts[0].data.palette[1].color, a.parts[0].data.palette[1].color)
	testing.expect(t, b.slot_legends && !a.slot_legends)
}

@(test)
a_picture_keeps_the_legends_it_was_written_in :: proc(t: ^testing.T) {
	// An RGBA picture saves as RGBA, byte for byte what the tools wrote
	// before palettes; a slot picture saves as slots.
	old, _ := parse_sprite_data(OLD_SPRITE)
	defer sprite_data_destroy(&old)
	testing.expect(t, !old.slot_legends)
	saved := sprite_data_text(&old)
	testing.expect(t, strings.contains(saved, "pal X 170,85,0,255 # the brass\n"), saved)
	testing.expect_value(t, saved, OLD_SPRITE) // comments and all

	conv, _, _, _ := picture_legends_to_slots(OLD_SPRITE, .Sprite, Limits{}, context.temp_allocator)
	fresh, _ := parse_sprite_data(conv)
	defer sprite_data_destroy(&fresh)
	testing.expect(t, fresh.slot_legends)
	saved = sprite_data_text(&fresh)
	testing.expect(t, strings.contains(saved, "pal X 6 # the brass\n"), saved)
	testing.expect(t, strings.contains(saved, "pal . 0,0,0,0\n"), saved) // transparent stays RGBA

	// A colour that is not a slot, in a slot picture, is still written as RGBA.
	append(&fresh.palette, Palette_Entry{'Q', {86, 42, 30, 255}})
	saved = sprite_data_text(&fresh)
	testing.expect(t, strings.contains(saved, "pal Q 86,42,30,255\n"), saved)
	// And so is a slot's colour, translucent: only an opaque slot is a slot.
	append(&fresh.palette, Palette_Entry{'T', {170, 85, 0, 128}})
	saved = sprite_data_text(&fresh)
	testing.expect(t, strings.contains(saved, "pal T 170,85,0,128\n"), saved)

	// A character the same.
	c, _ := parse_character("character x\nsize 1 1\nmode bega\npal o 1\npart front frames=1\nframe 0\no\n")
	defer character_destroy(&c)
	testing.expect(t, c.slot_legends)
	// (the writer names the shared legends again, from `#`)
	testing.expect(t, strings.contains(character_text(&c), "pal # 1\n"), character_text(&c))
	c.slot_legends = false
	testing.expect(t, strings.contains(character_text(&c), "pal # 0,0,170,255\n"), character_text(&c))
}

@(test)
the_legend_check_names_each_fault_by_its_line :: proc(t: ^testing.T) {
	known := [?]string{"default", "dusk"}
	ok := picture_legends_check(OLD_SPRITE, .Sprite, known[:], Limits{})
	testing.expect_value(t, len(ok.faults), 0)
	testing.expect_value(t, ok.rgba_slots, 2)
	testing.expect_value(t, ok.transparent, 1)
	testing.expect_value(t, ok.slots, 0)

	conv, _, _, _ := picture_legends_to_slots(OLD_SPRITE, .Sprite, Limits{}, context.temp_allocator)
	slots := picture_legends_check(conv, .Sprite, known[:], Limits{})
	testing.expect_value(t, len(slots.faults), 0)
	testing.expect_value(t, slots.slots, 2)

	cases := [?]struct {
		line, want: string,
	} {
		{"pal Q 64", "line 11: pal Q: no colour, or a slot past 15"},
		{"pal Q 16", "line 11: pal Q: slot 16 is past this game's 16 slots (pixel limit 4, game.limits)"},
		{"pal Q 1,171,254,255", "line 11: pal Q: slot 20 is past this game's 16 slots"}, // a key past them, as RGBA
		{"pal Q 6 7", "line 11: pal Q: no colour, or a slot past 15"},
		{"pal Q 86,42,30,255", "line 11: pal Q: 86,42,30,255 is not one of the 16 slots"},
		{"pal Q 170,85,0,200", "line 11: pal Q: 170,85,0,200 is not one of the 16 slots"},
		{"palette nite", "line 11: palette nite: there is no nite.palette"},
		{"palette dusk night", "line 11: a palette line is `palette <name>`"},
		{"palette", "line 11: a palette line is `palette <name>`"},
	}
	for c in cases {
		text, _ := strings.replace(OLD_SPRITE, "frame 0", strings.concatenate({c.line, "\nframe 0"}, context.temp_allocator), 1, context.temp_allocator)
		r := picture_legends_check(text, .Sprite, known[:], Limits{found = true})
		testing.expect_value(t, len(r.faults), 1)
		if len(r.faults) == 1 do testing.expect(t, strings.has_prefix(r.faults[0], c.want), r.faults[0])
	}
	named, _ := strings.replace(OLD_SPRITE, "frame 0", "palette dusk\nframe 0", 1, context.temp_allocator)
	r := picture_legends_check(named, .Sprite, known[:], Limits{})
	testing.expect_value(t, len(r.faults), 0)
	testing.expect_value(t, r.palette, "dusk")

	// A trailing comment on the palette line is not read, as the loader does not read it.
	noted, _ := strings.replace(OLD_SPRITE, "frame 0", "palette dusk # the evening one\nframe 0", 1, context.temp_allocator)
	r = picture_legends_check(noted, .Sprite, known[:], Limits{})
	testing.expect_value(t, len(r.faults), 0)
	testing.expect_value(t, r.palette, "dusk")

	// A ramp's words stop at a comment, whoever hands them over.
	ramp, read := parse_ramp({"brass", "000000", "AA5500", "#", "a", "decade", "old"})
	testing.expect(t, read)
	defer ramp_destroy(&ramp)
	testing.expect_value(t, len(ramp.steps), 2)
}
