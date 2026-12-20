package main

import ne "../../"
import "../pixel"
import "./character"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import rl "vendor:raylib"

// `nart palette check`, `nart convert` and the rows of `nart palette sheet`,
// on a small game written into a folder of its own.

@(private = "file")
SPRITE :: `# nengine sprite
# a lamp
sprite lamp
size 2 1
frames 1
mode bega
pal . 0,0,0,0
pal # 0,0,0,255
pal X 170,85,0,255
frame 0
#X
`

@(private = "file")
Game :: struct {
	dir: string, // the folder, owned
}

// A lamp at night: its left pixel is slot 1, which dusk shows as ega 8.
@(private = "file")
NIGHT :: `# nengine sprite
sprite yard.night
size 2 1
frames 1
mode bega
pal . 0,0,0,0
pal B 1
frame 0
B.
`

// A game: assets/palettes/{default,dusk}.palette, assets/scenes/yard.scene
// (painted by day and at night, a night line and a lamp-lit one, two
// people, a post always and a lantern when the lamps are lit),
// assets/scenes/shed.scene (a light whose every line has a `when=`, and a
// line a later one always overrides), assets/scenes/barn.scene (nobody
// in it), assets/sprites/lamp.sprite.
@(private = "file")
game_make :: proc(t: ^testing.T) -> (g: Game) {
	dir, err := os.make_directory_temp("", fmt.tprintf("nart_palettes_%v_*", os.get_pid()), context.allocator)
	testing.expect(t, err == nil)
	g.dir = dir
	for sub in ([]string{"assets", "assets/palettes", "assets/scenes", "assets/sprites", "assets/characters"}) {
		os.make_directory(fmt.tprintf("%v/%v", dir, sub))
	}
	card := ne.palette_file_text({name = "default", size = 16, palette = ne.PALETTE_DEFAULT})
	write(g, "assets/palettes/default.palette", card)
	dusk, _ := strings.replace(card, "palette default", "palette dusk", 1, context.temp_allocator)
	dusk, _ = strings.replace(dusk, "slot 1 1\n", "slot 1 8\n", 1, context.temp_allocator)
	write(g, "assets/palettes/dusk.palette", dusk)
	write(g, "assets/scenes/yard.scene", `scene yard
bg yard
palette night dusk
palette night default when=lamps_lit
obj teller pos=10,10 char=teller
obj teller2 pos=20,10 char=teller when=late
obj cook pos=30,10 char=cook
obj post pos=320,320 sprite=lamp
obj lantern pos=640,320 sprite=lamp when=lamps_lit
`)
	write(g, "assets/scenes/shed.scene", `scene shed
bg yard
palette night dusk when=late
palette day dusk
palette day default
`)
	write(g, "assets/scenes/barn.scene", "scene barn\nbg barn\n")
	write(g, "assets/scenes/porch.scene", "scene porch\nbg yard\npalette night dawn\n")
	write(g, "assets/scenes/yard.sprite", SPRITE)
	write(g, "assets/scenes/yard.night.sprite", NIGHT)
	write(g, "assets/sprites/lamp.sprite", SPRITE)
	return
}

@(private = "file")
write :: proc(g: Game, rel, text: string) {
	ne.write_data_file(fmt.tprintf("%v/%v", g.dir, rel), text)
}

@(private = "file")
at :: proc(g: Game, rel: string) -> string {
	return fmt.tprintf("%v/%v", g.dir, rel)
}

@(private = "file")
game_destroy :: proc(g: ^Game) {
	os.remove_all(g.dir)
	delete(g.dir)
}

@(test)
a_palette_file_is_checked_as_the_game_reads_it :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	names := make(map[string][]string, allocator = context.temp_allocator)
	lines, ok := check_file(at(g, "assets/palettes/dusk.palette"), &names)
	testing.expect(t, ok, strings.join(lines[:], "\n", context.temp_allocator))

	// A slot missing; a file whose name is not its palette's.
	text, _ := ne.read_data_file(at(g, "assets/palettes/dusk.palette"))
	short, _ := strings.replace(text, "slot 15 63\n", "", 1, context.temp_allocator)
	write(g, "assets/palettes/short.palette", short)
	lines, ok = check_file(at(g, "assets/palettes/short.palette"), &names)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(lines[0], "palette is called dusk"), lines[0])
	renamed, _ := strings.replace(short, "palette dusk", "palette short", 1, context.temp_allocator)
	write(g, "assets/palettes/short.palette", renamed)
	lines, ok = check_file(at(g, "assets/palettes/short.palette"), &names)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(lines[0], "slot(s) 15 missing"), lines[0])
}

@(test)
a_pictures_legends_and_palette_are_checked :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	names := make(map[string][]string, allocator = context.temp_allocator)
	lines, ok := check_file(at(g, "assets/sprites/lamp.sprite"), &names)
	testing.expect(t, ok)
	testing.expect(t, strings.contains(lines[0], "2 written as RGBA"), lines[0])

	// A palette the game has, and one it has not.
	named, _ := strings.replace(SPRITE, "mode bega\n", "mode bega\npalette dusk\n", 1, context.temp_allocator)
	write(g, "assets/sprites/named.sprite", named)
	lines, ok = check_file(at(g, "assets/sprites/named.sprite"), &names)
	testing.expect(t, ok, lines[0])
	unknown, _ := strings.replace(SPRITE, "mode bega\n", "mode bega\npalette dawn\n", 1, context.temp_allocator)
	write(g, "assets/sprites/unknown.sprite", unknown)
	lines, ok = check_file(at(g, "assets/sprites/unknown.sprite"), &names)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(lines[0], "line 7: palette dawn: there is no dawn.palette"), lines[0])

	// A slot out of range, and a colour that is no slot.
	bad, _ := strings.replace(SPRITE, "pal X 170,85,0,255", "pal X 16", 1, context.temp_allocator)
	write(g, "assets/sprites/bad.sprite", bad)
	lines, ok = check_file(at(g, "assets/sprites/bad.sprite"), &names)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(lines[0], "line 9: pal X"), lines[0])
	odd, _ := strings.replace(SPRITE, "pal X 170,85,0,255", "pal X 86,42,30,255", 1, context.temp_allocator)
	write(g, "assets/sprites/odd.sprite", odd)
	lines, ok = check_file(at(g, "assets/sprites/odd.sprite"), &names)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(lines[0], "86,42,30,255 is not one of the 16 slots"), lines[0])
}

@(test)
convert_writes_slots_and_the_picture_loads_the_same :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	path := at(g, "assets/sprites/lamp.sprite")
	said, ok := convert_file(path, true)
	testing.expect(t, ok, said)
	testing.expect(t, strings.contains(said, "2 legend(s) would be slots"), said)
	text, _ := ne.read_data_file(path)
	testing.expect_value(t, text, SPRITE) // --dry writes nothing

	said, ok = convert_file(path, false)
	testing.expect(t, ok, said)
	text, _ = ne.read_data_file(path)
	testing.expect(t, strings.contains(text, "pal X 6\n") && strings.contains(text, "# a lamp\n"), text)
	testing.expect(t, loads_the_same(SPRITE, text, .Sprite))
	said, ok = convert_file(path, false)
	testing.expect(t, ok && strings.contains(said, "already in slots"), said)

	names := make(map[string][]string, allocator = context.temp_allocator)
	lines, checked := check_file(path, &names)
	testing.expect(t, checked && strings.contains(lines[0], "ok, 2 slot legend(s)"), lines[0])
}

@(test)
convert_refuses_a_colour_that_is_no_slot_and_leaves_the_file :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	odd, _ := strings.replace(SPRITE, "pal X 170,85,0,255", "pal X 86,42,30,255", 1, context.temp_allocator)
	path := at(g, "assets/sprites/odd.sprite")
	write(g, "assets/sprites/odd.sprite", odd)
	said, ok := convert_file(path, false)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(said, "line 9: pal X: 86,42,30,255 is not one of the 16 slots"), said)
	text, _ := ne.read_data_file(path)
	testing.expect_value(t, text, odd)

	// Two texts that load differently are not the same picture.
	other, _ := strings.replace(SPRITE, "#X\n", "X#\n", 1, context.temp_allocator)
	testing.expect(t, !loads_the_same(SPRITE, other, .Sprite))
}

@(test)
a_sheet_has_a_row_for_each_light_and_line :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	b := new(pixel.Book)
	defer free(b)
	pixel.book_read(b, at(g, "assets"))
	defer pixel.book_destroy(b)
	rows := sheet_rows(b, "yard")
	labels := make([dynamic]string, context.temp_allocator)
	for r in rows do append(&labels, fmt.tprintf("%v (%v)", r.label, r.painting))
	got := strings.join(labels[:], "; ", context.temp_allocator)
	// Day and night are painted; sunset and sunrise borrow day's painting and
	// name no palette, so they are not lights the room has.
	testing.expect_value(t, got, "yard day: default (yard); yard night: dusk (yard.night); yard night: default  when=lamps_lit (yard.night)")
	testing.expect_value(t, rows[1].palette[1], 8)
	testing.expect_value(t, rows[2].palette[1], 1)

	// Its people, once each; and the rooms a character is drawn in.
	people := pixel.book_people_of(b, "yard")
	testing.expect_value(t, strings.join(people, " ", context.temp_allocator), "teller cook")
	rooms := pixel.book_rooms_of(b, "cook")
	testing.expect_value(t, len(rooms), 1)
}

@(test)
a_picture_is_seen_through_the_choice_named :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	s: pixel.Seen
	pixel.seen_open(&s, at(g, "assets/sprites/lamp.sprite"), "", "cook")
	defer pixel.seen_close(&s)
	testing.expect_value(t, s.palette, ne.PALETTE_DEFAULT)
	testing.expect(t, pixel.seen_pick(&s, "yard night"))  // as the room opens: the plain line
	testing.expect_value(t, s.palette[1], 8)
	testing.expect(t, pixel.seen_pick(&s, "yard night 2")) // the lamp-lit line
	testing.expect_value(t, s.palette[1], 1)
	testing.expect(t, pixel.seen_pick(&s, "palette dusk"))
	testing.expect_value(t, s.palette[1], 8)
	testing.expect(t, !pixel.seen_pick(&s, "yard nite"))
	testing.expect(t, !pixel.seen_pick(&s, "palette dawn"))
	testing.expect(t, !pixel.seen_pick(&s, "yard night 3"))
	testing.expect_value(t, s.palette[1], 8) // unchanged by a choice that names nothing
	// The cook's rooms come first, after the default.
	testing.expect_value(t, s.choices[1].key, "yard day")
	testing.expect_value(t, s.choices[1].note, "cook visits")
}

// --- fix round 1 ---

@(private = "file")
yard_book :: proc(g: Game) -> ^pixel.Book {
	b := new(pixel.Book)
	pixel.book_read(b, at(g, "assets"))
	return b
}

@(private = "file")
book_free :: proc(b: ^pixel.Book) {
	pixel.book_destroy(b)
	free(b)
}

@(test)
a_sheet_row_shows_the_room_and_its_objects_through_its_palette :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	b := yard_book(g)
	defer book_free(b)
	art := sheet_art_read(at(g, "assets"), nil)
	defer sheet_art_destroy(&art)
	rows := sheet_rows(b, "yard")
	testing.expect_value(t, len(rows), 3)

	dusk, _, dusk_objects, dusk_waiting := sheet_tile(b, &rows[1], nil, &art, 1)
	defer rl.UnloadImage(dusk)
	lit, _, lit_objects, _ := sheet_tile(b, &rows[2], nil, &art, 1)
	defer rl.UnloadImage(lit)
	// The night painting's slot 1, as each row's palette shows it.
	testing.expect_value(t, rl.GetImageColor(dusk, 0, 0), ne.ega_colour(8))
	testing.expect_value(t, rl.GetImageColor(lit, 0, 0), ne.ega_colour(1))
	// The post always; the lantern (its X at 200,99) only while the lamps are lit.
	testing.expect_value(t, dusk_objects, 1)
	testing.expect_value(t, dusk_waiting, 1)
	testing.expect_value(t, strings.join(flags_unset(pixel.book_room(b, "yard"), rows[:1], nil), " ", context.temp_allocator), "lamps_lit")
	testing.expect_value(t, len(flags_unset(pixel.book_room(b, "yard"), rows, nil)), 0) // the lamp-lit row sets it
	testing.expect_value(t, lit_objects, 2)
	black := rl.Color{0, 0, 0, 255}
	testing.expect_value(t, rl.GetImageColor(dusk, 200, 99), black)
	testing.expect(t, rl.GetImageColor(lit, 200, 99) != black)
	testing.expect(t, rl.GetImageColor(dusk, 100, 99) != black)

	// --flags sets a flag on every row.
	art.flags = {"lamps_lit"}
	flagged, _, flagged_objects, _ := sheet_tile(b, &rows[1], nil, &art, 1)
	defer rl.UnloadImage(flagged)
	testing.expect_value(t, flagged_objects, 2)
}

@(test)
a_light_with_only_when_lines_opens_plain_and_a_dead_line_says_so :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	b := yard_book(g)
	defer book_free(b)
	labels := make([dynamic]string, context.temp_allocator)
	for r in sheet_rows(b, "shed") do append(&labels, r.label)
	got := strings.join(labels[:], "; ", context.temp_allocator)
	testing.expect_value(t, got, "shed day: dusk  (never shown: a later line always holds); shed day: default; shed night: default  (as it opens); shed night: dusk  when=late")

	// With --flags, the row "as it opens" is the palette those flags choose.
	art := sheet_art_read(at(g, "assets"), nil)
	defer sheet_art_destroy(&art)
	art.flags = {"late"}
	shed := sheet_rows(b, "shed")
	tile, _, _, _ := sheet_tile(b, &shed[2], nil, &art, 1)
	defer rl.UnloadImage(tile)
	testing.expect_value(t, shed[2].palette[1], 8)
	testing.expect(t, strings.contains(shed[2].label, "with late"), shed[2].label)
	// A tried row keeps the file it was given.
	shed[2].tried = true
	shed[2].palette = ne.PALETTE_DEFAULT
	tried, _, _, _ := sheet_tile(b, &shed[2], nil, &art, 1)
	defer rl.UnloadImage(tried)
	testing.expect_value(t, shed[2].palette, ne.PALETTE_DEFAULT)

	// A line naming a palette with no file shows the default, and says so.
	rows := sheet_rows(b, "porch")
	testing.expect_value(t, len(rows), 2)
	testing.expect_value(t, rows[1].label, "porch night: dawn (no file: the default)")
	testing.expect_value(t, rows[1].palette, ne.PALETTE_DEFAULT)
}

@(test)
a_pictures_own_palette_and_the_rooms_are_offered_in_order :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	path := at(g, "assets/sprites/lamp.sprite")
	s: pixel.Seen
	defer pixel.seen_close(&s)

	// Its own palette is where it starts, and is not a choice made.
	pixel.seen_open(&s, path, "dusk", "")
	testing.expect_value(t, s.palette[1], 8)
	testing.expect(t, !pixel.seen_chosen(&s))
	testing.expect_value(t, s.choices[1].key, "palette dusk")

	// An own palette with no file shows the default, and says so.
	pixel.seen_open(&s, path, "dawn", "")
	testing.expect_value(t, s.palette, ne.PALETTE_DEFAULT)
	testing.expect(t, strings.contains(s.label, "(no file"), s.label)

	// A character's rooms first; a room it is not in has no note.
	pixel.seen_open(&s, path, "", "cook")
	testing.expect_value(t, s.choices[1].key, "yard day")
	barn := false
	for c in s.choices do if c.key == "barn day" {
		barn = true
		testing.expect_value(t, c.note, "")
	}
	testing.expect(t, barn)

	// shift+V from the start steps one choice at a time; from the last it
	// comes round to the first.
	pixel.seen_open(&s, path, "", "cook")
	pixel.seen_next(&s)
	testing.expect_value(t, s.key, s.choices[0].key)
	pixel.seen_next(&s)
	testing.expect_value(t, s.key, s.choices[1].key)
	testing.expect(t, pixel.seen_pick(&s, s.choices[len(s.choices) - 1].key))
	pixel.seen_next(&s)
	testing.expect_value(t, s.key, "default")
}

@(test)
a_picture_beside_the_game_sees_its_rooms_and_its_drafts :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	os.make_directory(at(g, "review"))
	os.make_directory(at(g, "review/x"))
	write(g, "review/x/pic.sprite", SPRITE)
	dusk, _ := ne.read_data_file(at(g, "assets/palettes/dusk.palette"))
	draft, _ := strings.replace(dusk, "palette dusk", "palette try", 1, context.temp_allocator)
	draft, _ = strings.replace(draft, "slot 1 8\n", "slot 1 9\n", 1, context.temp_allocator)
	write(g, "review/x/try.palette", draft)

	path := at(g, "review/x/pic.sprite")
	testing.expect_value(t, pixel.game_assets(path), at(g, "assets"))
	s: pixel.Seen
	defer pixel.seen_close(&s)
	pixel.seen_open(&s, path)
	testing.expect(t, pixel.seen_pick(&s, "yard night"))
	testing.expect_value(t, s.palette[1], 8)
	found := false
	for c in s.choices do if c.note == "a draft" do found = true
	testing.expect(t, found)
	testing.expect(t, pixel.seen_pick(&s, fmt.tprintf("palette %v", at(g, "review/x/try.palette"))))
	testing.expect_value(t, s.palette[1], 9)
	testing.expect(t, !strings.contains(s.label, g.dir), s.label) // no path from / on screen
	for c in s.choices do testing.expect(t, !strings.contains(c.label, g.dir), c.label)
	testing.expect(t, !pixel.seen_pick(&s, fmt.tprintf("palette %v", at(g, "review/x/none.palette"))))
	testing.expect_value(t, s.palette[1], 9)
}

@(test)
a_draft_picture_naming_the_draft_beside_it_is_seen_through_that_draft :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	os.make_directory(at(g, "review"))
	os.make_directory(at(g, "review/x"))
	dusk, _ := ne.read_data_file(at(g, "assets/palettes/dusk.palette"))
	draft, _ := strings.replace(dusk, "palette dusk", "palette try", 1, context.temp_allocator)
	draft, _ = strings.replace(draft, "slot 1 8\n", "slot 1 9\n", 1, context.temp_allocator)
	write(g, "review/x/try.palette", draft)
	own, _ := strings.replace(NIGHT, "mode bega\n", "mode bega\npalette try\n", 1, context.temp_allocator)
	write(g, "review/x/pic.sprite", own)
	path := at(g, "review/x/pic.sprite")

	// The editor and the png both open on the draft, and say it is one.
	s: pixel.Seen
	pixel.seen_open(&s, path, "try", "")
	testing.expect_value(t, s.palette[1], 9)
	testing.expect(t, strings.contains(s.label, "a draft beside it"), s.label)
	testing.expect(t, pixel.seen_own_found(&s))
	testing.expect(t, pixel.seen_pick(&s, "palette try"))
	testing.expect_value(t, s.palette[1], 9)
	pixel.seen_close(&s)
	p, label, ok := png_palette(path, "try", "", "")
	testing.expect(t, ok)
	testing.expect_value(t, p[1], 9)
	testing.expect(t, strings.contains(label, "a draft beside it"), label)
	// palette check passes it, and says the game has no such palette yet.
	names := make(map[string][]string, allocator = context.temp_allocator)
	lines, checked := check_file(path, &names)
	testing.expect(t, checked, lines[0])
	testing.expect(t, strings.contains(lines[0], "palette try (a draft beside it: the game has no such palette yet)"), lines[0])

	// With the draft gone, its palette is found nowhere: the png refuses
	// (no picture in the default passing for it), and the check fails.
	os.remove(at(g, "review/x/try.palette"))
	_, _, ok = png_palette(path, "try", "", "")
	testing.expect(t, !ok)
	_, _, ok = png_palette(path, "try", "", "default")
	testing.expect(t, ok) // a --seen choice still writes it
	clear(&names)
	lines, checked = check_file(path, &names)
	testing.expect(t, !checked, lines[0])
}

@(test)
a_path_on_screen_is_from_the_working_folder_or_only_its_file :: proc(t: ^testing.T) {
	cwd, _ := os.get_working_directory(context.temp_allocator)
	testing.expect_value(t, pixel.shown_path(fmt.tprintf("%v/a/b.palette", cwd)), "a/b.palette")
	testing.expect_value(t, pixel.shown_path("/nowhere/at/all/b.palette"), ".../b.palette")
	testing.expect_value(t, pixel.shown_path("a/b.palette"), "a/b.palette")
}

@(test)
a_png_is_written_through_the_palette_seen :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	path := at(g, "assets/scenes/yard.night.sprite")
	p, label, ok := png_palette(path, "", "", "yard night")
	testing.expect(t, ok)
	testing.expect(t, strings.has_prefix(label, "dusk"), label)
	d, read := ne.load_sprite_data(path)
	testing.expect(t, read)
	defer ne.sprite_data_destroy(&d)
	img := sprite_png_image(&d, 1, p)
	defer rl.UnloadImage(img)
	testing.expect_value(t, rl.GetImageColor(img, 0, 0), ne.ega_colour(8))
	_, _, ok = png_palette(path, "", "", "yard nite")
	testing.expect(t, !ok)
}

@(test)
convert_refuses_a_link_unless_told_to_follow :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	target := at(g, "assets/sprites/lamp.sprite")
	link := at(g, "assets/sprites/linked.sprite")
	testing.expect(t, os.symlink(target, link) == nil)
	said, ok := convert_file(link, false)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(said, "refused: a link to"), said)
	// The link's target is shown from the working folder, or as its file only: never from /.
	testing.expect(t, !strings.contains(said[strings.index(said, "a link to"):], g.dir), said)
	text, _ := ne.read_data_file(target)
	testing.expect_value(t, text, SPRITE)
	said, ok = convert_file(link, false, follow = true)
	testing.expect(t, ok, said)
	text, _ = ne.read_data_file(target)
	testing.expect(t, strings.contains(text, "pal X 6\n"), text)
}

@(test)
dither_and_ramp_take_a_slot_number :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	slotted, _ := strings.replace(SPRITE, "pal X 170,85,0,255", "pal X 6", 1, context.temp_allocator)
	slotted, _ = strings.replace(slotted, "#X\n", "XX\n", 1, context.temp_allocator)
	write(g, "assets/sprites/slotted.sprite", slotted)
	path := at(g, "assets/sprites/slotted.sprite")
	testing.expect(t, dither_cmd({path, "6", "0", "0.5", "bayer2"}))
	d, ok := ne.load_sprite_data(path)
	testing.expect(t, ok)
	defer ne.sprite_data_destroy(&d)
	// Half the brown is now slot 0's key: the two pixels are not the same.
	a := d.palette[ne.sprite_data_at(&d, 0, 0, 0)^].color
	b := d.palette[ne.sprite_data_at(&d, 0, 1, 0)^].color
	testing.expect(t, a != b)
	testing.expect(t, (a == ne.slot_key(6) || a == ne.slot_key(0)) && (b == ne.slot_key(6) || b == ne.slot_key(0)))
	// A slot past the game's sixteen is no colour.
	testing.expect(t, !dither_cmd({path, "16", "0", "0.5"}))
	testing.expect(t, ramp_cmd({path, "wood", "0", "6", "14"}))
	testing.expect(t, !ramp_cmd({path, "wood", "6", "99"}))
}

@(test)
check_with_slots_faults_rgba_and_any_check_faults_a_picture_with_no_legend :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	names := make(map[string][]string, allocator = context.temp_allocator)
	lines, ok := check_file(at(g, "assets/sprites/lamp.sprite"), &names, strict = true)
	testing.expect(t, !ok)
	testing.expect_value(t, len(lines), 1) // one line a picture, not one a legend
	testing.expect(t, strings.contains(lines[0], "2 legend(s) are slots written as RGBA, first at line 8 (--slots"), lines[0])
	lines, ok = check_file(at(g, "assets/scenes/yard.night.sprite"), &names, strict = true)
	testing.expect(t, ok, lines[0])

	write(g, "assets/sprites/bare.sprite", "# nengine sprite\nsprite bare\nsize 1 1\nframes 1\nmode bega\nframe 0\n#\n")
	lines, ok = check_file(at(g, "assets/sprites/bare.sprite"), &names)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(lines[0], "no `pal` legend above it"), lines[0])

	// A legend written with a tab is a legend.
	tabbed, _ := strings.replace(SPRITE, "pal X 170", "pal\tX 170", 1, context.temp_allocator)
	write(g, "assets/sprites/tabbed.sprite", tabbed)
	lines, ok = check_file(at(g, "assets/sprites/tabbed.sprite"), &names)
	testing.expect(t, ok && strings.contains(lines[0], "ok, 2 slot legend(s)"), lines[0])
	said, converted := convert_file(at(g, "assets/sprites/tabbed.sprite"), true)
	testing.expect(t, converted, said)
	testing.expect(t, strings.contains(said, "2 legend(s) would be slots"), said)
}

// A game's limits size every command: at 5-6 a palette gives 32 slots and a
// picture may name slots 16-31; at 4-6 the same picture is a fault. A limits
// file is checked as the engine reads it, and one that does not read stops
// every command on its game's files.
@(test)
the_games_limits_size_every_command :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	names := make(map[string][]string, allocator = context.temp_allocator)
	HIGH :: "# nengine sprite\nsprite high\nsize 2 1\nframes 1\nmode bega\npal . 0,0,0,0\npal X 6\npal Y 20\nframe 0\nXY\n"
	write(g, "assets/sprites/high.sprite", HIGH)

	// 4-6 (no file): slot 20 is past the game's sixteen.
	lines, ok := check_file(at(g, "assets/sprites/high.sprite"), &names)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(lines[0], "line 8: pal Y: slot 20 is past this game's 16 slots (pixel limit 4: no game.limits)"), lines[0])
	// No game.limits was found: the check says to name the game.
	testing.expect_value(t, len(lines), 2)
	if len(lines) == 2 do testing.expect(t, strings.has_suffix(lines[1], pixel.NO_LIMITS_HINT), lines[1])
	// The png is refused too, never drawn with slot 20 black.
	_, _, drawn := png_palette(at(g, "assets/sprites/high.sprite"), "", "", "")
	testing.expect(t, !drawn)

	// 5-6: the sixteen-slot palettes are now short, and the picture is fine.
	write(g, "assets/game.limits", "# nengine limits\npixel_limit 5\npalette_limit 6\n")
	testing.expect_value(t, pixel.game_palette_slots(pixel.game_assets(at(g, "assets/sprites/high.sprite"))), 32)
	lines, ok = check_file(at(g, "assets/game.limits"), &names)
	testing.expect(t, ok)
	testing.expect_value(t, lines[0], fmt.tprintf("%v: ok, limits 5-6: 32 slots, EGA's 64 colours", at(g, "assets/game.limits")))
	clear(&names)
	lines, ok = check_file(at(g, "assets/sprites/high.sprite"), &names)
	testing.expect(t, ok, strings.join(lines[:], "\n", context.temp_allocator))
	lines, ok = check_file(at(g, "assets/palettes/dusk.palette"), &names)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(lines[0], "a palette gives all 32"), lines[0])
	testing.expect(t, palette_new({at(g, "assets/palettes/wide.palette")}))
	text, _ := ne.read_data_file(at(g, "assets/palettes/wide.palette"))
	testing.expect(t, strings.contains(text, "slot 31 23\n"), text) // the card's 32nd: CARD_ORDER[31]
	lines, ok = check_file(at(g, "assets/palettes/wide.palette"), &names)
	testing.expect(t, ok, strings.join(lines[:], "\n", context.temp_allocator))
	// A sixteen-slot palette carried over: its sixteen kept, 16-31 the card's
	// own, each colour not shown already (dusk's slot 1 is EGA 8, the card's
	// slot 17: no colour twice, so 17 takes the next, 9, and 31 takes 24).
	testing.expect(t, palette_new({at(g, "assets/palettes/dusk32.palette"), at(g, "assets/palettes/dusk.palette")}))
	text, _ = ne.read_data_file(at(g, "assets/palettes/dusk32.palette"))
	testing.expect(t, strings.contains(text, "palette dusk32\n") && strings.contains(text, "slot 1 8\n") && strings.contains(text, "slot 16 6\n") && strings.contains(text, "slot 17 9\n") && strings.contains(text, "slot 31 24\n"), text)
	lines, ok = check_file(at(g, "assets/palettes/dusk32.palette"), &names)
	testing.expect(t, ok, strings.join(lines[:], "\n", context.temp_allocator))
	// A new character has every one of the game's slots in every pose.
	testing.expect(t, character.write_blank(at(g, "assets/characters/diver.char"), "diver"))
	diver, diver_ok := ne.load_character(at(g, "assets/characters/diver.char"))
	testing.expect(t, diver_ok)
	defer ne.character_destroy(&diver)
	for &part in diver.parts do testing.expect_value(t, len(part.data.palette), 33) // transparent, then 32 slots
	ctext, _ := ne.read_data_file(at(g, "assets/characters/diver.char"))
	testing.expect(t, strings.contains(ctext, "pal K 20\n"), ctext)

	// The png of it, through the card at 32: slot 20 shows the card's colour.
	d, read := ne.load_sprite_data(at(g, "assets/sprites/high.sprite"))
	testing.expect(t, read)
	defer ne.sprite_data_destroy(&d)
	img := sprite_png_image(&d, 1, ne.palette_card(32))
	defer rl.UnloadImage(img)
	testing.expect_value(t, rl.GetImageColor(img, 1, 0), ne.ega_colour(ne.CARD_ORDER[20]))

	// A default palette with no file: its check fails as the game's load does,
	// and nothing of the game is drawn through a guess.
	write(g, "assets/game.limits", "pixel_limit 5\npalette_limit 6\ndefault_palette nosuch\n")
	lines, ok = check_file(at(g, "assets/game.limits"), &names)
	testing.expect(t, !ok)
	testing.expect_value(t, lines[0], fmt.tprintf("%v: line 3: default_palette nosuch: there is no nosuch.palette", at(g, "assets/game.limits")))
	_, _, drawn = png_palette(at(g, "assets/sprites/high.sprite"), "", "", "")
	testing.expect(t, !drawn)
	// A picture of that game fails its check as the game would, its limits
	// file named with no folder above the working one (here, outside it).
	lines, ok = check_file(at(g, "assets/sprites/high.sprite"), &names)
	testing.expect(t, !ok)
	testing.expect_value(t, lines[0], fmt.tprintf("%v: its game's %v: line 3: default_palette nosuch: there is no nosuch.palette", at(g, "assets/sprites/high.sprite"), pixel.shown_path(at(g, "assets/game.limits"))))

	// A limits file not built: it fails its check, and so does every file of its game.
	write(g, "assets/game.limits", "pixel_limit 5\npalette_limit 7\n")
	lines, ok = check_file(at(g, "assets/game.limits"), &names)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(lines[0], "line 2: palette_limit 7: not built yet"), lines[0])
	ls, lok := check_file(at(g, "assets/sprites/high.sprite"), &names)
	testing.expect(t, !lok)
	testing.expect(t, strings.contains(ls[0], fmt.tprintf("its game's %v: line 2", pixel.shown_path(at(g, "assets/game.limits")))), ls[0])
	if k := strings.index(ls[0], "its game's"); k >= 0 do testing.expect(t, !strings.contains(ls[0][k:], g.dir), ls[0])
	lines, ok = check_file(at(g, "assets/sprites/high.sprite"), &names)
	testing.expect(t, !ok)
	testing.expect(t, strings.contains(lines[0], "its game's") && strings.contains(lines[0], "palette_limit 7"), lines[0])
	// The book stops at the fault: no palette is read at a size nobody set.
	bk := new(pixel.Book)
	defer free(bk)
	pixel.book_read(bk, pixel.game_assets(at(g, "assets/sprites/high.sprite")))
	defer pixel.book_destroy(bk)
	testing.expect(t, strings.contains(bk.problem, "palette_limit 7"), bk.problem)
	testing.expect_value(t, len(bk.names), 0)
	said, converted := convert_file(at(g, "assets/sprites/lamp.sprite"), true)
	testing.expect(t, !converted)
	testing.expect(t, strings.contains(said, "palette_limit 7"), said)
}

// A picture or a palette with no game.limits found: what would be lost or
// drawn black is refused, and the drawer is told to name the game.
@(test)
a_file_outside_any_game_is_told_to_name_it :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", fmt.tprintf("nart_loose_%v_*", os.get_pid()), context.allocator)
	testing.expect(t, err == nil)
	defer {os.remove_all(dir); delete(dir)}
	HIGH :: "# nengine sprite\nsprite high\nsize 2 1\nframes 1\nmode bega\npal . 0,0,0,0\npal X 6\npal Y 20\nframe 0\nXY\n"
	high := fmt.tprintf("%v/high.sprite", dir)
	testing.expect(t, os.write_entire_file(high, transmute([]u8)string(HIGH)) == nil)
	// mode bega would snap slot 20 into the sixteen: refused, the file as it was.
	testing.expect(t, !mode_cmd({high, "bega"}))
	text, _ := ne.read_data_file(high)
	testing.expect_value(t, text, HIGH)
	// ramp and dither: slot 20 is no slot of a game with no file.
	testing.expect(t, !ramp_cmd({high, "sea", "1", "20"}))
	testing.expect(t, !dither_cmd({high, "6", "20", "0.5"}))
	// A palette of 32: refused, with the hint.
	wide := fmt.tprintf("%v/wide.palette", dir)
	np := ne.Named_Palette{name = "wide", size = 32, palette = ne.palette_card(32)}
	testing.expect(t, os.write_entire_file(wide, transmute([]u8)ne.palette_file_text(np)) == nil)
	names := make(map[string][]string, allocator = context.temp_allocator)
	lines, ok := check_file(wide, &names)
	testing.expect(t, !ok)
	testing.expect_value(t, len(lines), 2)
	if len(lines) == 2 {
		testing.expect(t, strings.contains(lines[0], "slot 16 is past this game's 16"), lines[0])
		testing.expect(t, strings.has_suffix(lines[1], pixel.NO_LIMITS_HINT), lines[1])
	}
	testing.expect(t, !palette_new({fmt.tprintf("%v/copy.palette", dir), wide}))
}

// --- phase 5c: kept slots and hosts' palettes ---

// A game that keeps slots for its boxes: `palette check` holds a palette to
// them as the game's load does (with the line), `palette new` writes them
// (a light's with --light), and `--seen "host <palette> <light>"` finds a
// host's palette as the game does.
@(test)
the_kept_slots_are_checked_and_seeded :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	write(g, "assets/game.limits", "pixel_limit 4\npalette_limit 6\nkept ink 0 0\nkept paper 15 55\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	names := make(map[string][]string, allocator = context.temp_allocator)
	lines, ok := check_file(at(g, "assets/game.limits"), &names)
	testing.expect(t, ok)
	if ok do testing.expect(t, strings.has_suffix(lines[0], ", 3 kept slot(s); a base palette shows EGA 0 1 4 20 55 only in the kept slots"), lines[0])
	clear(&names)
	lines, ok = check_file(at(g, "assets/palettes/dusk.palette"), &names)
	testing.expect(t, !ok)
	if len(lines) > 0 do testing.expect_value(t, lines[0], fmt.tprintf("%v: line 18: slot 15 is EGA 63; game.limits keeps slot 15 for the boxes' paper as EGA 55 (its line 4)", at(g, "assets/palettes/dusk.palette")))
	testing.expect(t, palette_new({at(g, "assets/palettes/night.palette"), "--light", "night"}))
	text, _ := ne.read_data_file(at(g, "assets/palettes/night.palette"))
	testing.expect(t, strings.contains(text, "slot 15 55\n") && strings.contains(text, "slot 6 1\n") && strings.contains(text, "slot 0 0\n"), text)
	lines, ok = check_file(at(g, "assets/palettes/night.palette"), &names)
	testing.expect(t, ok, strings.join(lines[:], "\n", context.temp_allocator))
	if ok do testing.expect(t, strings.has_suffix(lines[0], "; kept slots: night"), lines[0])
	testing.expect(t, !palette_new({at(g, "assets/palettes/x.palette"), "--light", "dusk"}))
	testing.expect(t, palette_new({at(g, "assets/palettes/owl.palette")}))
	testing.expect(t, palette_new({at(g, "assets/palettes/owl.night.palette"), "--light", "night"}))

	s: pixel.Seen
	pixel.seen_open(&s, at(g, "assets/sprites/lamp.sprite"))
	defer pixel.seen_close(&s)
	testing.expect(t, pixel.seen_pick(&s, "host owl night"))
	testing.expect_value(t, s.palette[6], 1)
	testing.expect(t, pixel.seen_pick(&s, "host owl sunrise")) // borrows sunset's, then day's: owl.palette
	testing.expect_value(t, s.palette[6], 20)
	testing.expect(t, pixel.seen_pick(&s, "host owl"))
	testing.expect_value(t, s.palette[6], 20)
	testing.expect(t, !pixel.seen_pick(&s, "host nobody night"))
	testing.expect(t, !pixel.seen_pick(&s, "host owl dusk"))
}

// `palette check --kept` reports what a picture's kept slots show in each
// light it is shown in: never a fault (a kept slot is paint too, 20 Dec
// 2026); what changes with the light is said.
@(test)
a_picture_in_a_kept_slot_is_reported_by_the_lights_it_shows_in :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	write(g, "assets/game.limits", "pixel_limit 4\npalette_limit 6\nkept ink 0 0\nkept rule 5 day 20 sunset 4 night 1 sunrise 4\n")
	// A lamp painting black (slot 0, the ink's, the same in every light) and
	// brown (slot 6, not kept).
	lines, ok := kept_check_file(at(g, "assets/sprites/lamp.sprite"))
	testing.expect(t, ok, strings.join(lines[:], "\n", context.temp_allocator))
	testing.expect(t, strings.has_suffix(lines[0], "lamp.sprite: paints 1 px in slot 0: the ink's EGA 0 in every light: the same wherever it is shown"), lines[0])
	testing.expect_value(t, len(lines), 1)

	// A base sprite painting slot 5, shown in every light: it changes.
	five, _ := strings.replace(SPRITE, "pal X 170,85,0,255", "pal X 5", 1, context.temp_allocator)
	write(g, "assets/sprites/sign.sprite", five)
	lines, ok = kept_check_file(at(g, "assets/sprites/sign.sprite"))
	all := strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, ok, all)
	testing.expect(t, strings.contains(all, "sign.sprite: paints 1 px in slot 5: the rule's EGA 20 by day; the rule's EGA 4 at sunset and at sunrise; the rule's EGA 1 at night: it changes colour with the light"), all)
	// The run's last line counts them (fix round 2).
	testing.expect_value(t, kept_summary({"s: paints 1 px in slot 5: ...: it changes colour with the light", "a: ok, paints in no kept slot", "b: paints 1 px in slot 0: the ink's EGA 0 in every light: the same wherever it is shown", "c: ...: kept there only; elsewhere its palette decides", "d: cannot read"}, 4),
		"kept: 4 picture(s): 1 slot(s) change colour with the light, 1 kept there only, 1 the same wherever shown; 1 picture(s) paint in no kept slot; 1 other line(s)")

	// The night painting alone: one colour. With a sunset painting too, the
	// base shows by day only and the sunset one at sunset and sunrise (both 4).
	write(g, "assets/sprites/sign.night.sprite", five)
	lines, ok = kept_check_file(at(g, "assets/sprites/sign.night.sprite"))
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, ok, all)
	testing.expect(t, strings.contains(all, "sign.night.sprite: paints 1 px in slot 5: the rule's EGA 1 at night: the same wherever it is shown"), all)
	write(g, "assets/sprites/sign.sunset.sprite", five)
	lines, _ = kept_check_file(at(g, "assets/sprites/sign.sunset.sprite"))
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, strings.contains(all, "slot 5: the rule's EGA 4 at sunset and at sunrise: the same wherever it is shown"), all)
	lines, _ = kept_check_file(at(g, "assets/sprites/sign.sprite"))
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, strings.contains(all, "slot 5: the rule's EGA 20 by day: the same wherever it is shown"), all)

	// A character, in every light.
	c := ne.character_new("teller", 2, 1)
	defer ne.character_destroy(&c)
	part := ne.character_add_part(&c, "front", 16)
	append(&part.data.palette, ne.Palette_Entry{'R', ne.slot_key(5)})
	part.data.pixels[0] = u8(len(part.data.palette) - 1)
	write(g, "assets/characters/teller.char", ne.character_text(&c))
	lines, ok = kept_check_file(at(g, "assets/characters/teller.char"))
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, ok, all)
	testing.expect(t, strings.contains(all, "teller.char: paints 1 px in slot 5: the rule's EGA 20 by day; the rule's EGA 4 at sunset and at sunrise; the rule's EGA 1 at night: it changes colour with the light"), all)

	// Kept slots that move with the light: fair hair in the caption's slot
	// turns apricot at sunset, and is the palette's own at night.
	write(g, "assets/game.limits", "pixel_limit 4\npalette_limit 6\nkept ink 0 0\nkept caption day 5 62 sunset 5 46 night 11 59 sunrise 5 62\n")
	lines, ok = kept_check_file(at(g, "assets/characters/teller.char"))
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, ok, all)
	testing.expect(t, strings.contains(all, "teller.char: paints 1 px in slot 5: the caption's EGA 62 by day and at sunrise; the caption's EGA 46 at sunset; its palette's own colour at night: it changes colour with the light"), all)
	// A slot kept in one light only: what it shows there, and no claim for the
	// rest, which its palette decides (review B, fault 4).
	write(g, "assets/game.limits", "pixel_limit 4\npalette_limit 6\nkept ink 0 0\nkept rule day 6 20 sunset 5 4 night 1 1 sunrise 6 20\n")
	lines, ok = kept_check_file(at(g, "assets/characters/teller.char"))
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, ok, all)
	testing.expect(t, strings.contains(all, "teller.char: paints 1 px in slot 5: its palette's own colour by day, at night and at sunrise; the rule's EGA 4 at sunset: kept there only; elsewhere its palette decides"), all)
	write(g, "assets/game.limits", "pixel_limit 4\npalette_limit 6\nkept ink 0 0\nkept caption day 5 62 sunset 5 46 night 11 59 sunrise 5 62\n")
	// A painting for night alone, in a slot kept only by day and at sunset: not said.
	lines, ok = kept_check_file(at(g, "assets/sprites/sign.night.sprite"))
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, ok && !strings.contains(all, "slot 5"), all)

	// A game that keeps nothing.
	write(g, "assets/game.limits", "pixel_limit 4\npalette_limit 6\n")
	lines, ok = kept_check_file(at(g, "assets/sprites/sign.sprite"))
	testing.expect(t, ok && strings.has_suffix(lines[0], "ok, its game keeps no slots"), lines[0])
}

// No colour twice (20 Dec 2026): `palette check` refuses a palette
// that shows a colour in two slots, in the load's words; `palette new
// --light night` gives the slot that shows night's rule its own colour.
@(test)
a_palette_with_a_colour_twice_is_refused_and_new_gives_each_its_own :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	names := make(map[string][]string, allocator = context.temp_allocator)
	text, _ := ne.read_data_file(at(g, "assets/palettes/default.palette"))
	twice, _ := strings.replace(text, "palette default", "palette twice", 1, context.temp_allocator)
	twice, _ = strings.replace(twice, "slot 9 57\n", "slot 9 1\n", 1, context.temp_allocator)
	write(g, "assets/palettes/twice.palette", twice)
	lines, ok := check_file(at(g, "assets/palettes/twice.palette"), &names)
	testing.expect(t, !ok)
	all := strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, strings.contains(all, "twice.palette: line ") && strings.contains(all, ": slot 9 is EGA 1, as slot 1 is (line ") && strings.has_suffix(all, "): a palette shows each colour once"), all)

	// Seeded with night's kept colours: the rule (slot 6) is EGA 1, so slot
	// 1 (blue) is given the nearest colour nobody shows.
	write(g, "assets/game.limits", "# nengine limits\npixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	testing.expect(t, palette_new({"--light", "night", at(g, "assets/palettes/owl.night.palette")}))
	made, _ := ne.read_data_file(at(g, "assets/palettes/owl.night.palette"))
	np, problem, parsed := ne.parse_palette_file(made, "owl.night", ne.PALETTE_SLOTS)
	testing.expect(t, parsed, problem)
	defer ne.named_palette_destroy(&np)
	testing.expect_value(t, np.palette[6], 1)
	testing.expect(t, np.palette[1] != 1, made)
	seen: [64]bool
	for i in 0 ..< 16 {
		testing.expect(t, !seen[np.palette[i]], made)
		seen[np.palette[i]] = true
	}
	testing.expect_value(t, np.palette[4], 4) // sunset's rule: not night's palette's business

	// No --light: a base, which every light's kept slots may be set into, so
	// slot 1 (night's rule) and slot 4 (sunset's) both take their own.
	testing.expect(t, palette_new({at(g, "assets/palettes/eyes.palette")}))
	base_text, _ := ne.read_data_file(at(g, "assets/palettes/eyes.palette"))
	base, why, base_ok := ne.parse_palette_file(base_text, "eyes", ne.PALETTE_SLOTS)
	testing.expect(t, base_ok, why)
	defer ne.named_palette_destroy(&base)
	testing.expect_value(t, base.palette[6], 20)
	testing.expect(t, base.palette[1] != 1 && base.palette[4] != 4, base_text)
	for li in ne.Light {
		lit := base.palette
		limits, _ := game_limits_or_fault(at(g, "assets/palettes/eyes.palette"))
		ne.palette_set_kept(&lit, limits, li)
		testing.expect_value(t, ne.palette_repeat_fault(limits, lit, 16, light = li), "")
	}
}

// The game's default is a base (fix round 1): `palette check` holds it, and
// any file given `--base`, to every light's kept set, in the game's words;
// a game.limits says what a base may show only in the kept slots.
@(test)
the_default_and_a_base_are_checked_in_every_light :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	names := make(map[string][]string, allocator = context.temp_allocator)
	write(g, "assets/game.limits", "# nengine limits\npixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	text, _ := ne.read_data_file(at(g, "assets/palettes/default.palette"))
	lines, ok := check_file(at(g, "assets/palettes/default.palette"), &names)
	testing.expect(t, !ok)
	all := strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, strings.contains(all, "default.palette: the default under a close-up, a card or a cut shot at sunset: default.palette, with sunset's kept slots set in: line "), all)
	testing.expect(t, strings.contains(all, ": slot 4 is EGA 4, which game.limits keeps in slot 6 for the boxes' rule at sunset (its line 4): a palette shows each colour once"), all)
	// The same numbers under another name pass alone, and are refused as a base.
	other, _ := strings.replace(text, "palette default", "palette other", 1, context.temp_allocator)
	write(g, "assets/palettes/other.palette", other)
	lines, ok = check_file(at(g, "assets/palettes/other.palette"), &names)
	testing.expect(t, ok, strings.join(lines[:], "\n", context.temp_allocator))
	lines, ok = check_file(at(g, "assets/palettes/other.palette"), &names, base = true)
	testing.expect(t, !ok)
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, strings.contains(all, "other.palette: as a base at sunset: other.palette, with sunset's kept slots set in: "), all)
	lines, ok = check_file(at(g, "assets/game.limits"), &names)
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, strings.contains(all, "; a base palette shows EGA 1 4 20 only in the kept slots"), all)
}

// palette new's line for a slot it moved says the colours as near and the
// other way out: the kept colour may be the one to change.
@(test)
a_move_says_the_other_way_out :: proc(t: ^testing.T) {
	lim, problem, ok := ne.parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	testing.expect(t, ok, problem)
	p := ne.PALETTE_DEFAULT
	ne.palette_set_kept(&p, lim, .Night)
	moves := ne.palette_unrepeat(&p, lim, 16, .Night)
	defer delete(moves)
	testing.expect_value(t, len(moves), 1)
	if len(moves) != 1 do return
	testing.expect_value(t, moves[0], [2]int{1, 1})
	words := move_words("night.palette", lim, p, 16, {.Night}, moves[0])
	testing.expect(t, strings.has_prefix(words, "night.palette: slot 1 was EGA 1, a colour the boxes' rule keeps at night: now EGA "), words)
	testing.expect(t, strings.has_suffix(words, " (no colour twice; or the kept colour is the one to change)"), words)
}

// Kept slots that move with the light: the limits line says where a base
// may show each kept colour, and `--host` holds a host's file as the game
// does (its lights, and every handover), where `--base` would refuse a file
// the game never shows so.
@(test)
a_hosts_palette_is_held_as_the_game_holds_it :: proc(t: ^testing.T) {
	g := game_make(t)
	defer game_destroy(&g)
	write(g, "assets/game.limits", "pixel_limit 4\npalette_limit 6\nkept ink 0 0\nkept quiet 8 56\nkept paper 10 55\nkept rule day 6 20 sunset 4 4 night 1 1 sunrise 6 20\nkept caption day 14 62 sunset 14 46 night 11 59 sunrise 14 62\n")
	names := make(map[string][]string, allocator = context.temp_allocator)
	lines, ok := check_file(at(g, "assets/game.limits"), &names)
	testing.expect(t, ok)
	if ok do testing.expect(t, strings.has_suffix(lines[0], ", 5 kept slot(s), some moving with the light; a base palette shows each kept colour only where it is kept: EGA 0 in slot 0, 1 in slot 1, 4 in slot 4, 20 in slot 6, 46 in slot 14, 55 in slot 10, 56 in slot 8, 59 in slot 11, 62 in slot 14"), lines[0])
	palette :: proc(name: string, p: ne.Palette) -> string {
		b := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&b, "# nengine palette\npalette %v\n", name)
		for i in 0 ..< 16 do fmt.sbprintf(&b, "slot %v %v\n", i, p[i])
		return strings.to_string(b)
	}
	def := ne.PALETTE_DEFAULT
	def[10] = 55
	eyes := def
	eyes[6] = 46 // apricot where day keeps its rule: day's set always covers it
	sunset := def
	sunset[14] = 46
	write(g, "assets/palettes/default.palette", palette("default", def))
	write(g, "assets/palettes/eyes.palette", palette("eyes", eyes))
	write(g, "assets/palettes/eyes.sunset.palette", palette("eyes.sunset", sunset))
	write(g, "assets/palettes/eyes.night.palette", palette("eyes.night", def))
	write(g, "assets/palettes/eyes.sunrise.palette", palette("eyes.sunrise", def))
	clear(&names)
	lines, ok = check_file(at(g, "assets/palettes/eyes.palette"), &names, host = true)
	all := strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, ok, all)
	testing.expect(t, strings.has_suffix(all, "; a host's, shown by day: each colour once in its light and in every handover"), all)
	clear(&names)
	lines, ok = check_file(at(g, "assets/palettes/eyes.palette"), &names, base = true)
	testing.expect(t, !ok)
	// With no night file, the base is shown at night as well, and the
	// handover with the room still at sunset shows apricot twice.
	os.remove(at(g, "assets/palettes/eyes.night.palette"))
	clear(&names)
	lines, ok = check_file(at(g, "assets/palettes/eyes.palette"), &names, host = true)
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, !ok)
	testing.expect(t, strings.has_suffix(all, "eyes.palette: as a host's at night, in the handover with the room still at sunset: eyes.palette, with night's kept slots set in and sunset's over them: line 9: slot 6 is EGA 46, which game.limits keeps in slot 14 for the boxes' caption at sunset (its line 7): a palette shows each colour once"), all)
	testing.expect_value(t, host_lights("eyes", palettes_near(at(g, "assets/palettes/eyes.palette"), &names)), bit_set[ne.Light]{.Day, .Night})
	testing.expect_value(t, host_lights("eyes.sunset", palettes_near(at(g, "assets/palettes/eyes.palette"), &names)), bit_set[ne.Light]{.Sunset})
	// A file named for a light carries the set of every light that finds it,
	// as the load holds it: with no sunrise file, sunrise borrows the
	// sunset one, which shows apricot where sunrise keeps yellow (review B).
	clear(&names)
	lines, ok = check_file(at(g, "assets/palettes/eyes.sunset.palette"), &names, host = true)
	testing.expect(t, ok, strings.join(lines[:], "\n", context.temp_allocator))
	os.remove(at(g, "assets/palettes/eyes.sunrise.palette"))
	clear(&names)
	lines, ok = check_file(at(g, "assets/palettes/eyes.sunset.palette"), &names, host = true)
	all = strings.join(lines[:], "\n", context.temp_allocator)
	testing.expect(t, !ok)
	testing.expect(t, strings.has_suffix(all, "eyes.sunset.palette: as a host's at sunrise: eyes.sunset.palette line 17: slot 14 is EGA 46; game.limits keeps slot 14 for the boxes' caption as EGA 62 at sunrise (its line 7)"), all)
}
