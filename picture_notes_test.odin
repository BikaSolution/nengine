package nengine

import "core:strings"
import "core:testing"

@(private = "file")
NOTED_SPRITE :: `# nengine sprite
# a lamp, drawn by hand
#   the flame is two frames
sprite lamp # the brass one
size 2 2
frames 2
mode bega
ramp brass 000000 AA5500 # a decade old

# the glass
pal . 0,0,0,0
pal X 6 # the brass
pal Y 14
frame 0
XY
YX
# the second flame, a pixel higher
frame 1 # hold=4 later
YX
XY
# the end of the lamp
`

@(test)
a_sprite_saves_with_its_comments :: proc(t: ^testing.T) {
	d, ok := parse_sprite_data(NOTED_SPRITE)
	testing.expect(t, ok)
	defer sprite_data_destroy(&d)
	testing.expect_value(t, sprite_data_text(&d), NOTED_SPRITE)

	// A pixel changed: every comment stays where it stood.
	sprite_data_at(&d, 1, 0, 0)^ = 1
	out := sprite_data_text(&d)
	want, _ := strings.replace(NOTED_SPRITE, "frame 1 # hold=4 later\nYX\n", "frame 1 # hold=4 later\nXX\n", 1, context.temp_allocator)
	testing.expect_value(t, out, want)

	// A legend gone: its comment is kept, at the end.
	ordered_remove(&d.palette, 2) // Y
	out = sprite_data_text(&d)
	testing.expect(t, strings.has_suffix(out, "# the end of the lamp\n"), out)
	testing.expect(t, strings.contains(out, "pal X 6 # the brass\n"), out)
	again, read := parse_sprite_data(out)
	testing.expect(t, read)
	defer sprite_data_destroy(&again)
	testing.expect_value(t, sprite_data_text(&again), out)
}

// What a trailing comment says is never read: saved twice, the ramp keeps
// its two tones, the frame holds one tick, the walk keeps its own fps.
@(test)
a_trailing_comment_is_kept_and_never_read :: proc(t: ^testing.T) {
	d, ok := parse_sprite_data(NOTED_SPRITE)
	testing.expect(t, ok)
	defer sprite_data_destroy(&d)
	testing.expect_value(t, d.name, "lamp")
	testing.expect_value(t, len(d.ramps), 1)
	testing.expect_value(t, len(d.ramps[0].steps), 2)
	testing.expect_value(t, sprite_data_hold(&d, 1), 1)
	text := NOTED_SPRITE
	for _ in 0 ..< 2 {
		again, read := parse_sprite_data(text)
		testing.expect(t, read)
		text = strings.clone(sprite_data_text(&again), context.temp_allocator)
		testing.expect_value(t, len(again.ramps[0].steps), 2)
		testing.expect_value(t, sprite_data_hold(&again, 1), 1)
		sprite_data_destroy(&again)
	}
	testing.expect_value(t, text, NOTED_SPRITE)

	c, read := parse_character(NOTED_CHARACTER)
	testing.expect(t, read)
	defer character_destroy(&c)
	walk := character_part(&c, "walk")
	testing.expect(t, walk != nil)
	if walk != nil do testing.expect_value(t, walk.fps, 6)
	if walk != nil do testing.expect_value(t, walk.step, 0) // the comment's step=3 is not read
	testing.expect_value(t, len(c.ramps), 1)
	if len(c.ramps) == 1 do testing.expect_value(t, len(c.ramps[0].steps), 2)
	testing.expect_value(t, character_text(&c), NOTED_CHARACTER)
}

// A frame removed: its note goes to the end with it, and each later frame's
// note moves down with its frame.
@(test)
a_removed_frames_note_goes_with_it :: proc(t: ^testing.T) {
	THREE :: "# nengine sprite\nsprite flame\nsize 1 1\nframes 3\nmode bega\npal X 6\n# the first\nframe 0\nX\n# the second\nframe 1\nX\n# the third\nframe 2\nX\n"
	d, ok := parse_sprite_data(THREE)
	testing.expect(t, ok)
	defer sprite_data_destroy(&d)
	// As the editors remove frame 1 (pixel.canvas_remove_frame), then the notes.
	ordered_remove(&d.pixels, 1)
	d.frames -= 1
	notes_frame_removed(&d.notes, "frame ", 1)
	testing.expect_value(t, sprite_data_text(&d), "# nengine sprite\nsprite flame\nsize 1 1\nframes 2\nmode bega\npal X 6\n# the first\nframe 0\nX\n# the third\nframe 1\nX\n# the second\n")
}

@(private = "file")
NOTED_CHARACTER :: `# nengine character
# a cook, in her apron
character cook
size 2 2
mode bega
ramp skin 000000 AA5500 # her own
pal # 9 # the apron
pal o 0
part front frames=1
frame 0
#o
o#
# the walk: four frames, the arms swing
part walk frames=1 fps=6 # step=3 and fps=8 were too fast
frame 0
o#
#o
`

@(test)
a_character_saves_with_its_comments :: proc(t: ^testing.T) {
	c, ok := parse_character(NOTED_CHARACTER)
	testing.expect(t, ok)
	defer character_destroy(&c)
	testing.expect_value(t, character_text(&c), NOTED_CHARACTER)

	// A pose added before the walk: the walk's note stays above the walk.
	inject_at(&c.parts, 1, Character_Part{name = strings.clone("sit"), data = sprite_data_new("sit", 2, 2, 1)})
	append(&c.parts[1].data.palette, ..c.parts[0].data.palette[:])
	out := character_text(&c)
	testing.expect(t, strings.contains(out, "..\n# the walk: four frames, the arms swing\npart walk"), out)
	testing.expect(t, strings.contains(out, "# a cook, in her apron\ncharacter cook\n"), out)
	testing.expect(t, strings.contains(out, "pal # 9 # the apron\n"), out)
}
