package nengine

import "core:os"
import "core:strings"
import "core:testing"
import rl "vendor:raylib"

@(private = "file")
LOOKS := [?]Glance {
	{look = "beam", secs = 3, at = {100, 100}, line = "Along the beam."},
	{look = "moth", secs = 4, at = {300, 120}},
	{look = "yard", room = "yard", secs = 2, at = {50, 50}, line = "Outside."},
}

@(private = "file")
SHY := [?]Glance{{look = "lamp", secs = 1}, {look = "shout", secs = 1, leaves = true}}

@(private = "file")
HOSTS := [?]Host {
	{name = "cat", attention = LOOKS[:]},
	{name = "owl", from = 20 * 60, until = 28 * 60, attention = LOOKS[:]},
	{name = "moth", attention = SHY[:]},
	{name = "ghost", anywhere = true, only = "haunted", attention = LOOKS[:]},
}

// How each world's rides ended, kept on the world (w.user) and not in a
// global: the tests run side by side.
@(private = "file")
Ended :: struct {
	host:      string,
	broke_off: bool,
	count:     int,
}

@(private = "file")
ended_of :: proc(w: ^World) -> ^Ended {
	return cast(^Ended)w.user
}

@(private = "file")
cat_house :: proc() -> World {
	w: World
	w.vocab = vocab_join({{.Noun, "cat", ""}, {.Noun, "owl", ""}, {.Noun, "moth", ""}, {.Noun, "face", ""}}, context.temp_allocator)
	w.hosts = HOSTS[:]
	w.clock_start, w.clock_step = 19 * 60 + 30, 4
	w.on_ride_end = proc(w: ^World, h: ^Host, broke_off: bool) {
		e := ended_of(w)
		e^ = {h.name, broke_off, e.count + 1}
	}
	house := Scene{name = "house"}
	for name in ([]string{"cat", "owl", "moth"}) do append(&house.objects, Object{name = name})
	append(&w.scenes, house, Scene{name = "yard"})
	w.player.pos = {200, 400}
	w.user = new(Ended)
	return w
}

@(private = "file")
done :: proc(w: ^World) {
	free(ended_of(w))
	destroy_world(w)
}

@(test)
a_host_must_be_known_here_and_awake :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)

	testing.expect_value(t, ride(&w, "dog"), Ride_Outcome.Unknown)
	testing.expect_value(t, ride(&w, "owl"), Ride_Outcome.Not_Now) // 19:30, and it wakes at 20:00
	testing.expect_value(t, ride(&w, "ghost"), Ride_Outcome.Not_Now) // not haunted
	w.current = 1
	testing.expect_value(t, ride(&w, "cat"), Ride_Outcome.Not_Here)
	w.current = 0

	tick(&w, 8) // 20:02
	testing.expect_value(t, ride(&w, "owl"), Ride_Outcome.Started)
	testing.expect_value(t, ride(&w, "cat"), Ride_Outcome.Already)
}

@(test)
going_under_then_the_loop :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)

	testing.expect_value(t, ride(&w, "cat"), Ride_Outcome.Started)
	testing.expect(t, riding(&w))
	testing.expect(t, ride_glance(&w) == nil) // still going under

	update_ride(&w, GOING_SECS)
	testing.expect_value(t, ride_glance(&w).look, "beam")
	testing.expect_value(t, message(&w), "Along the beam.")

	update_ride(&w, 3)
	testing.expect_value(t, ride_glance(&w).look, "moth")
	update_ride(&w, 4)
	testing.expect_value(t, ride_glance(&w).look, "yard")
	testing.expect_value(t, w.ride.cam_room, 1) // a cut into the other room
	update_ride(&w, 2)
	testing.expect_value(t, ride_glance(&w).look, "beam") // round again

	// Its line was said the first time round, and is not said again.
	w.message_len = 0
	update_ride(&w, 3)
	update_ride(&w, 4)
	update_ride(&w, 2)
	testing.expect_value(t, message(&w), "")
}

@(test)
wait_moves_on_and_standing_comes_back :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)
	ride(&w, "cat")
	settle_ride(&w)

	run_command(&w, "wait")
	testing.expect_value(t, ride_glance(&w).look, "moth")
	run_command(&w, "stand up")
	testing.expect_value(t, w.ride.phase, Ride_Phase.Coming)
	update_ride(&w, COMING_SECS)
	testing.expect(t, !riding(&w))
	testing.expect_value(t, ended_of(&w).host, "cat")
	testing.expect(t, !ended_of(&w).broke_off)

	room, pos, ok := ride_body(&w)
	testing.expect(t, ok)
	testing.expect_value(t, room, "house")
	testing.expect_value(t, pos, [2]f32{200, 400})
}

@(test)
a_host_can_break_off :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)
	ride(&w, "moth")
	settle_ride(&w)
	update_ride(&w, 1) // the lamp
	update_ride(&w, 1) // the shout: over
	testing.expect_value(t, w.ride.phase, Ride_Phase.Coming)
	settle_ride(&w)
	testing.expect_value(t, ended_of(&w).count, 1)
	testing.expect(t, ended_of(&w).broke_off)
}

@(test)
anything_else_while_riding_is_the_games :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)
	ride(&w, "cat")
	settle_ride(&w)

	run_command(&w, "take moth")
	testing.expect_value(t, message(&w), "You can only wait, or come back.")

	w.on_ride_command = proc(w: ^World, cmd: Command) -> bool {
		if cmd.noun != "face" do return false
		say(w, "It doesn't know what a face is.")
		return true
	}
	run_command(&w, "look at face")
	testing.expect_value(t, message(&w), "It doesn't know what a face is.")
	run_command(&w, "look")
	testing.expect_value(t, message(&w), "Along the beam.")
	testing.expect(t, riding(&w)) // none of that ended it
}

@(test)
a_thing_only_a_host_sees_at_one_glance :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)
	append(&w.scenes[0].objects, Object{name = "mouse", only = "late", host_only = true, host_looks = "moth, beam"})
	m := &w.scenes[0].objects[len(w.scenes[0].objects) - 1]
	set_flag(&w, "late", true)
	refresh_world(&w)
	testing.expect(t, m.host_sees)
	testing.expect(t, object_drawn(m, true, "moth"))  // one of its glances
	testing.expect(t, object_drawn(m, true, "beam"))  // spaces in the list are nothing
	testing.expect(t, !object_drawn(m, true, "door")) // another glance
	testing.expect(t, !object_drawn(m, true))         // no glance named
	testing.expect(t, !object_drawn(m, false, "moth")) // her own eyes, whatever the glance
	set_flag(&w, "late", false)
	refresh_world(&w)
	testing.expect(t, !object_drawn(m, true, "moth")) // its hour still rules

	// Going under, the view already shows the first glance; riding, the
	// current one; coming back, the last.
	set_flag(&w, "late", true)
	refresh_world(&w)
	testing.expect_value(t, ride(&w, "cat"), Ride_Outcome.Started)
	h := ride_host(&w)
	testing.expect_value(t, host_view_look(&w, h), h.attention[0].look)
	update_ride(&w, GOING_SECS)
	testing.expect_value(t, w.ride.phase, Ride_Phase.Riding)
	testing.expect_value(t, host_view_look(&w, h), h.attention[w.ride.glance].look)
}

// A host whose first glance is not there at first: going under must
// show the second, by name.
@(private = "file")
SKIPS := [?]Glance {
	{look = "door", only = "door_open", secs = 3},
	{look = "shelf", secs = 3},
	{look = "stair", secs = 3},
}

@(private = "file")
SKIP_HOSTS := [?]Host{{name = "cat", attention = SKIPS[:]}}

@(test)
glances_by_name_through_a_ride :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)
	w.hosts = SKIP_HOSTS[:]
	append(&w.scenes[0].objects, Object{name = "jar", host_only = true, host_looks = "stair"})
	append(&w.scenes[0].objects, Object{name = "dust", host_only = true, host_looks = "shelf"})
	refresh_world(&w)
	h := &w.hosts[0]
	look :: proc(w: ^World, h: ^Host) -> string {return host_view_look(w, h)}

	testing.expect_value(t, ride(&w, "cat"), Ride_Outcome.Started)
	testing.expect_value(t, w.ride.phase, Ride_Phase.Going)
	testing.expect_value(t, look(&w, h), "shelf") // "door" is not there: the view shows the second
	testing.expect(t, sees(&w, "dust") && !sees(&w, "jar"))
	update_ride(&w, GOING_SECS)
	testing.expect_value(t, w.ride.phase, Ride_Phase.Riding)
	testing.expect_value(t, look(&w, h), "shelf")
	run_command(&w, "wait")
	testing.expect_value(t, look(&w, h), "stair")
	testing.expect(t, sees(&w, "jar") && !sees(&w, "dust"))
	// The harness's `!ride` reads the same list, and shuts the view behind it.
	said := bang(&w, "ride", nil)
	testing.expectf(t, strings.contains(said, "looking at stair; ") && strings.has_suffix(said, "; host sees jar"), "%v", said)
	testing.expect(t, !drawing_host_view && drawing_look == "")
	come_back(&w)
	testing.expect_value(t, w.ride.phase, Ride_Phase.Coming)
	testing.expect_value(t, look(&w, h), "stair") // coming back, the last glance fades
	testing.expect(t, sees(&w, "jar"))
}

// A host never sees itself: its object is in the room she sees going under and
// coming back, and not in the view through its own eyes.
@(test)
a_host_is_not_in_its_own_view :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)
	in_the_room :: proc(w: ^World) -> bool {
		sc := &w.scenes[w.ride.cam_room]
		items, _ := room_items(w, sc, false)
		for it in items do if it.obj >= 0 && sc.objects[it.obj].name == "cat" do return true
		return false
	}
	testing.expect_value(t, ride(&w, "cat"), Ride_Outcome.Started)
	testing.expect(t, in_the_room(&w)) // her own eyes, the handover's room
	testing.expect(t, !sees(&w, "cat"))
	update_ride(&w, GOING_SECS)
	testing.expect_value(t, w.ride.phase, Ride_Phase.Riding)
	testing.expect(t, !sees(&w, "cat"))
	// The whole name, and not one that begins like it.
	append(&w.scenes[0].objects, Object{name = "catnip"})
	testing.expect(t, sees(&w, "catnip"))
	// Nor in another room it looks into.
	append(&w.scenes[1].objects, Object{name = "cat"})
	update_ride(&w, 3)
	update_ride(&w, 4)
	testing.expect_value(t, ride_glance(&w).look, "yard")
	testing.expect_value(t, w.ride.cam_room, 1)
	testing.expect(t, !sees(&w, "cat"))
	come_back(&w)
	testing.expect(t, in_the_room(&w) && !sees(&w, "cat"))
	// A thing of that name marked `seen=host` is asked for, and stays.
	append(&w.scenes[w.ride.cam_room].objects, Object{name = "cat", host_only = true, host_sees = true})
	testing.expect(t, sees(&w, "cat"))
}

// Another host sees it, and so does a host's view drawn while nobody rides.
@(test)
a_host_is_seen_by_another :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)
	host_view_begin(&w, &w.hosts[0]) // a host's view, and nobody riding
	items, _ := room_items(&w, &w.scenes[0], false)
	host_view_end()
	seen := 0
	for it in items do if it.obj >= 0 && w.scenes[0].objects[it.obj].name == "cat" do seen += 1
	testing.expect_value(t, seen, 1)
	tick(&w, 8)
	testing.expect_value(t, ride(&w, "owl"), Ride_Outcome.Started)
	update_ride(&w, GOING_SECS)
	testing.expect_value(t, w.ride.phase, Ride_Phase.Riding)
	testing.expect(t, sees(&w, "cat") && !sees(&w, "owl"))
}

// What the host's view draws, read as `!ride` reads it: the room's drawing
// list round host_view_begin and host_view_end.
@(private = "file")
sees :: proc(w: ^World, name: string) -> bool {
	sc := &w.scenes[w.ride.cam_room]
	host_view_begin(w, ride_host(w))
	items, _ := room_items(w, sc, false)
	host_view_end()
	for it in items do if it.obj >= 0 && sc.objects[it.obj].name == name do return true
	return false
}

@(test)
a_glance_list_matches_whole_names_and_survives_the_file :: proc(t: ^testing.T) {
	m := Object{host_only = true, host_sees = true, host_looks = "moth, beam"}
	testing.expect(t, object_drawn(&m, true, "moth"))
	testing.expect(t, !object_drawn(&m, true, "mot"))   // a prefix is not the name
	testing.expect(t, !object_drawn(&m, true, "beams")) // nor a longer one
	testing.expect(t, !object_drawn(&m, false, "moth")) // her own eyes

	s, ok := parse_scene("scene s\nobj mouse pos=1,1 seen=host glance=moth,beam\n", nil)
	testing.expect(t, ok)
	defer {free_scene_strings(&s); delete(s.objects); delete(s.exits); delete(s.triggers); delete(s.walk_area); delete(s.scenery)}
	testing.expect_value(t, len(s.objects), 1)
	testing.expect_value(t, s.objects[0].host_looks, "moth,beam")
	testing.expect(t, s.objects[0].host_only)
	text := scene_text(&s)
	testing.expect_value(t, strings.count(text, " glance=moth,beam"), 1)
}

@(test)
a_thing_only_a_host_sees :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)
	append(&w.scenes[0].objects, Object{name = "mouse", only = "late", host_only = true})
	m := &w.scenes[0].objects[len(w.scenes[0].objects) - 1]

	refresh_world(&w)
	testing.expect(t, m.hidden && !m.host_sees) // not its hour: nobody sees it
	testing.expect(t, !object_drawn(m, true))

	set_flag(&w, "late", true)
	refresh_world(&w)
	testing.expect(t, m.hidden) // to the parser, nearness, sight and the rest, never here
	testing.expect(t, object_here(&w.scenes[0], "mouse") == nil)
	testing.expect(t, m.host_sees)
	testing.expect(t, !object_drawn(m, false)) // her own eyes
	testing.expect(t, object_drawn(m, true))   // the host's

	// Going under, and coming back: the handover draws her own room, and only
	// draw_host_view ever turns drawing_host_view on.
	testing.expect_value(t, ride(&w, "cat"), Ride_Outcome.Started)
	testing.expect_value(t, w.ride.phase, Ride_Phase.Going)
	testing.expect(t, !drawing_host_view)
	testing.expect(t, !object_drawn(m, drawing_host_view))
	settle_ride(&w)
	come_back(&w)
	testing.expect(t, !object_drawn(m, drawing_host_view))

	// A thing in a file says so, and is written back the same.
	parsed, ok := parse_scene("scene barn\nobj mouse pos=10,20 when=late seen=host\nobj cat pos=30,20\n", nil)
	testing.expect(t, ok)
	append(&w.scenes, parsed) // freed with the world
	sc := &w.scenes[len(w.scenes) - 1]
	testing.expect(t, sc.objects[0].host_only && !sc.objects[1].host_only)
	out := scene_text(sc)
	testing.expect(t, strings.contains(out, "seen=host"))
	testing.expect_value(t, strings.count(out, "seen=host"), 1)
}

@(test)
tones_stay_in_the_palette :: proc(t: ^testing.T) {
	greys := palette_map_tones({0, 8, 7, 15})
	testing.expect_value(t, greys[0], 0)   // black stays black
	testing.expect_value(t, greys[15], 15) // white stays white
	testing.expect_value(t, greys[7], 7)
	for m in greys do testing.expect(t, m == 0 || m == 8 || m == 7 || m == 15)

	// A keener eye: everything lighter, nothing outside its tones.
	keen := palette_map_tones({0, 1, 8, 7, 15}, 2.2)
	testing.expect_value(t, keen[8], 7) // dark grey, seen by a night animal, is light
	testing.expect_value(t, keen[0], 0) // and black is still black
	testing.expect_value(t, palette_map_same()[9], 9)
}

// A map covers every slot a game may have: a game's map of its sixteen
// leaves every slot past them as it is, a tone map greys them as it greys the
// sixteen, and the shaders take a texel only to the game's own keys, so a
// sixteen-slot game is mapped exactly as before there were more.
@(test)
a_map_covers_the_games_slots :: proc(t: ^testing.T) {
	for c, i in BEGA do testing.expect_value(t, ega_colour(CARD_ORDER[i]), c) // tones of the sixteen are as they were
	hand := palette_map_of({0, 1, 2, 1, 4, 1, 6, 8, 8, 1, 2, 3, 12, 5, 6, 7})
	testing.expect_value(t, hand[3], 1)
	for i in 16 ..< PALETTE_SLOTS_MAX do testing.expect_value(t, hand[i], u8(i))
	greys := palette_map_tones({0, 8, 7, 15})
	for m in greys do testing.expect(t, m == 0 || m == 8 || m == 7 || m == 15)
	testing.expect_value(t, greys[63], 15) // EGA 55, a pale yellow, greys to white: a slot past 15 is greyed, not kept

	key :: proc(c: rl.Color) -> [3]f32 {return {f32(c.r), f32(c.g), f32(c.b)} / 255}
	old := map_slots
	defer map_slots = old
	map_slots = PALETTE_SLOTS
	from, to := palette_map_uniforms(hand)
	for i in 0 ..< 16 {
		testing.expect_value(t, from[i], key(BEGA[i]))
		testing.expect_value(t, to[i], key(BEGA[hand[i]]))
	}
	for i in 16 ..< PALETTE_SLOTS_MAX do testing.expect_value(t, from[i], [3]f32{9, 9, 9}) // out of reach
	map_slots = 32
	from, to = palette_map_uniforms(hand)
	testing.expect_value(t, from[20], key(SLOT_KEYS[20]))
	testing.expect_value(t, to[20], key(SLOT_KEYS[20])) // kept
	testing.expect_value(t, from[40], [3]f32{9, 9, 9})
	from, to = palette_map_uniforms(greys)
	testing.expect_value(t, to[20], key(BEGA[greys[20]]))
}

@(test)
where_the_body_was_left_is_saved :: proc(t: ^testing.T) {
	base := os.get_env("TMPDIR", context.temp_allocator)
	if base == "" do base = "/tmp"
	dir := strings.concatenate({base, "/nengine-save-ride"}, context.temp_allocator)
	os.remove_all(dir)
	defer os.remove_all(dir)

	w := cat_house()
	defer done(&w)
	w.save_name = dir
	ride(&w, "cat")
	settle_ride(&w)
	come_back(&w)
	settle_ride(&w)
	testing.expect(t, save_game(&w, 1))

	w.ride = {}
	testing.expect(t, load_game(&w, 1))
	room, pos, ok := ride_body(&w)
	testing.expect(t, ok)
	testing.expect_value(t, room, "house")
	testing.expect_value(t, pos, [2]f32{200, 400})
}

// The same animal in two rooms, looking at two things: each declaration with
// a room is only that room's, and the first one here is the one ridden.
@(test)
a_host_with_a_room_lives_only_there :: proc(t: ^testing.T) {
	w := cat_house()
	defer done(&w)
	barn := [?]Host {
		{name = "cat", room = "yard", attention = SHY[:]},
		{name = "cat", room = "house", attention = LOOKS[:]},
	}
	w.hosts = barn[:]
	testing.expect_value(t, ride(&w, "cat"), Ride_Outcome.Started)
	testing.expect_value(t, ride_host(&w), &w.hosts[1])
	w.ride = {}

	// In the yard, with a cat in it, the yard's.
	append(&w.scenes[1].objects, Object{name = "cat"})
	w.current = 1
	testing.expect_value(t, ride(&w, "cat"), Ride_Outcome.Started)
	testing.expect_value(t, ride_host(&w), &w.hosts[0])
}

@(private = "file")
OVERHEAD := [?]Glance{{look = "above", room = "sky", secs = 3, at = {512, 300}, line = "The farm, from above."}}

@(private = "file")
HAWKS := [?]Host{{name = "hawk", attention = OVERHEAD[:]}}

@(test)
a_host_in_a_room_with_no_floor_is_ridden :: proc(t: ^testing.T) {
	w: World
	defer destroy_world(&w)
	w.vocab = vocab_join({{.Noun, "hawk", ""}}, context.temp_allocator)
	w.hosts = HAWKS[:]
	deck := Scene{name = "deck"}
	append(&deck.objects, Object{name = "hawk"})
	append(&w.scenes, deck, Scene{name = "sky"}) // no walk line at all
	testing.expect_value(t, ride(&w, "hawk"), Ride_Outcome.Started)
	update_ride(&w, GOING_SECS)
	testing.expect_value(t, ride_glance(&w).look, "above")
	testing.expect_value(t, w.ride.cam_room, 1)
	testing.expect_value(t, message(&w), "The farm, from above.")
}

@(test)
the_harness_plays_out_a_ride_nobody_typed :: proc(t: ^testing.T) {
	// A beat sends her under: a scripted ride. In play its frames take it
	// round and it ends itself; the harness, which has no frames, does the
	// same, and does not leave her answering every later line as a passenger.
	w := cat_house()
	defer done(&w)
	set_flag(&w, "haunted")
	beats := []Beat{{name = "possessed", until = 48 * 60, on_play = proc(w: ^World) {ride(w, "ghost")}}}
	w.beats = beats
	run_script(&w, "!clock")
	testing.expect(t, !riding(&w))
	testing.expect_value(t, ended_of(&w).host, "ghost")
	testing.expect_value(t, ended_of(&w).count, 1)
	clear_flags(&w)
}

@(test)
the_harness_leaves_her_own_ride_to_her :: proc(t: ^testing.T) {
	// Under already when the line ends (the command's own ride): she stays
	// there until she WAITs or gets up, as at the prompt.
	w := cat_house()
	defer done(&w)
	ride(&w, "cat")
	run_script(&w, "!clock")
	testing.expect(t, riding(&w))
	testing.expect_value(t, ended_of(&w).count, 0)
}
