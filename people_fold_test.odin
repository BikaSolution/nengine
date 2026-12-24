package nengine

import "core:strings"
import "core:testing"

// The people in a host's view (Host.people), the pictures a scene marks as
// people (`people=true`), and the harness's test tint (`!tint`).

// White to light grey, or, for a picture painted for the light, to yellow: so
// a test can see which the rule was told.
@(private = "file")
folds_white :: proc(w: ^World, scene: ^Scene, light: Light, painted: bool) -> Palette_Map {
	m := palette_map_same()
	m[15] = 14 if painted else 7
	return m
}

@(private = "file")
night_tint :: proc(w: ^World, scene: ^Scene, light: Light) -> Palette_Map {
	m := palette_map_same()
	if light == .Night do m[9] = 1
	return m
}

@(private = "file")
yard :: proc(hosts: []Host) -> World {
	w: World
	w.vocab = vocab_join({{.Noun, "owl", ""}}, context.temp_allocator)
	w.hosts = hosts
	w.light_tint = night_tint
	s := Scene{name = "yard"}
	append(&s.objects, Object{name = "owl"})
	append(&w.scenes, s)
	return w
}

@(test)
a_host_folds_the_people_in_its_view :: proc(t: ^testing.T) {
	looks := [?]Glance{{look = "yard", secs = 3}}
	hosts := [?]Host{{name = "owl", people = folds_white, attention = looks[:]}}
	w := yard(hosts[:])
	defer destroy_world(&w)
	sc := &w.scenes[0]
	refresh_world(&w)

	// Her own eyes: nobody's fold.
	testing.expect(t, people_fold(&w) == nil)
	testing.expect_value(t, ride(&w, "owl"), Ride_Outcome.Started)
	// The handover draws her own room, and that is not the host's view.
	testing.expect_value(t, w.ride.phase, Ride_Phase.Going)
	testing.expect(t, people_fold(&w) == nil)

	host_view_begin(&w, &w.hosts[0])
	fold := people_fold(&w)
	host_view_end()
	testing.expect(t, fold != nil)
	testing.expect(t, people_fold(&w) == nil) // and shut again behind it

	// What each thing is drawn through, at night, in the host's view.
	tint := room_tint(&w, sc, .Night)
	testing.expect_value(t, tint[9], 1)
	plain, person := palette_map_same(), folds_white(&w, sc, .Night, false)
	painted := folds_white(&w, sc, .Night, true)
	unlit := Object{name = "crate"}
	testing.expect_value(t, thing_tint(&w, sc, &unlit, .Night, tint, fold), tint)
	lit := Object{name = "wall"}
	lit.lit.painted = {.Day, .Night}
	testing.expect_value(t, thing_tint(&w, sc, &lit, .Night, tint, fold), plain)
	testing.expect_value(t, thing_tint(&w, sc, &lit, .Sunset, tint, fold), tint) // not painted for this one
	lamp := Object{name = "lamp", glow = true}
	testing.expect_value(t, thing_tint(&w, sc, &lamp, .Night, tint, fold), plain)
	// A picture of people goes through the fold, painted or not, and it is told.
	pair := Object{name = "pair", people = true}
	testing.expect_value(t, thing_tint(&w, sc, &pair, .Night, tint, fold), person)
	pair.lit.painted = {.Night}
	testing.expect_value(t, thing_tint(&w, sc, &pair, .Night, tint, fold), painted)
	testing.expect_value(t, thing_tint(&w, sc, &pair, .Day, tint, fold), person)
	pair.lit.painted, pair.glow = {}, true
	testing.expect_value(t, thing_tint(&w, sc, &pair, .Night, tint, fold), painted)
	// With no fold (her own eyes) the mark says nothing.
	testing.expect_value(t, thing_tint(&w, sc, &pair, .Night, tint, nil), plain)
	pair.glow = false
	testing.expect_value(t, thing_tint(&w, sc, &pair, .Night, tint, nil), tint)
}

@(test)
a_host_with_no_fold_folds_nobody :: proc(t: ^testing.T) {
	looks := [?]Glance{{look = "yard", secs = 3}}
	hosts := [?]Host{{name = "owl", attention = looks[:]}}
	w := yard(hosts[:])
	defer destroy_world(&w)
	refresh_world(&w)
	testing.expect_value(t, ride(&w, "owl"), Ride_Outcome.Started)
	host_view_begin(&w, &w.hosts[0])
	defer host_view_end()
	testing.expect(t, people_fold(&w) == nil)
}

@(test)
a_picture_of_people_survives_the_file :: proc(t: ^testing.T) {
	s, ok := parse_scene("scene yard\nobj pair pos=10,20 seen=host people=true\nobj crate pos=30,20\nobj sign pos=40,20 people=false\n", nil)
	testing.expect(t, ok)
	defer {free_scene_strings(&s); delete(s.objects); delete(s.exits); delete(s.triggers); delete(s.walk_area); delete(s.scenery)}
	testing.expect_value(t, len(s.objects), 3)
	testing.expect(t, s.objects[0].people && !s.objects[1].people && !s.objects[2].people)
	text := scene_text(&s)
	testing.expect_value(t, strings.count(text, "people="), 1)

	back, again := parse_scene(text, nil)
	testing.expect(t, again)
	defer {free_scene_strings(&back); delete(back.objects); delete(back.exits); delete(back.triggers); delete(back.walk_area); delete(back.scenery)}
	testing.expect_value(t, len(back.objects), 3)
	testing.expect(t, back.objects[0].people && !back.objects[1].people && !back.objects[2].people)
}

// `!ride` names the pictures the host folds, from the list its view is drawn
// from: a marked one that is there now, and none for a host that folds nobody.
@(test)
the_harness_says_whom_a_host_folds :: proc(t: ^testing.T) {
	looks := [?]Glance{{look = "yard", secs = 3}}
	hosts := [?]Host{{name = "owl", people = folds_white, attention = looks[:]}}
	w := yard(hosts[:])
	defer destroy_world(&w)
	append(&w.scenes[0].objects, Object{name = "pair", people = true}, Object{name = "hand", people = true, only = "late"}, Object{name = "crate"})
	refresh_world(&w)
	testing.expect_value(t, ride(&w, "owl"), Ride_Outcome.Started)
	settle_ride(&w)
	said := bang(&w, "ride", nil)
	testing.expectf(t, strings.has_suffix(said, "; folds pair"), "%v", said)
	set_flag(&w, "late", true)
	refresh_world(&w)
	said = bang(&w, "ride", nil)
	testing.expectf(t, strings.has_suffix(said, "; folds pair, hand") || strings.has_suffix(said, "; folds hand, pair"), "%v", said)
	w.hosts[0].people = nil
	said = bang(&w, "ride", nil)
	testing.expectf(t, !strings.contains(said, "folds"), "%v", said)
}

@(test)
a_test_tint_stands_in_for_the_games :: proc(t: ^testing.T) {
	w := yard(nil)
	defer destroy_world(&w)
	sc := &w.scenes[0]
	testing.expect_value(t, bang(&w, "tint", nil), "the tint is the game's")
	bang(&w, "tint 15>7, 14>6", nil)
	for l in Light {
		m := room_tint(&w, sc, l)
		testing.expect(t, m[15] == 7 && m[14] == 6 && m[9] == 9) // every light, and the game's own 9>1 gone
	}
	bang(&w, "tint 9>1", nil) // a second replaces the first
	testing.expect_value(t, room_tint(&w, sc, .Day)[15], 15)
	testing.expect_value(t, room_tint(&w, sc, .Day)[9], 1)
	testing.expect_value(t, bang(&w, "tint 16>1", nil), "!tint: 16>1: this game's slots are 0 to 15")
	testing.expect_value(t, room_tint(&w, sc, .Day)[9], 1) // a bad one changes nothing
	testing.expect(t, strings.has_prefix(bang(&w, "tint white", nil), "!tint: \"white\" is not a slot sent to a slot"))
	bang(&w, "tint off", nil)
	testing.expect_value(t, room_tint(&w, sc, .Night), night_tint(&w, sc, .Night)) // the game's, back
	testing.expect_value(t, room_tint(&w, sc, .Day), palette_map_same())
}
