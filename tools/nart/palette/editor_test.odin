package palette

import ne "../../../"
import ui "../../ui"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

// What the editor writes keeps the file's comments, and is refused when it
// would not read back as the palette on screen.

@(private = "file")
FILE :: `# nengine palette
# a dusk for testing
palette dusk # the warm one
slot 0 0 black
# the sky
slot 1 8 sky
slot 2 2
slot 3 3
slot 4 4
slot 5 5
slot 6 20 brown # was 6
slot 7 7
slot 8 56
slot 9 57
slot 10 58
slot 11 59
slot 12 60
slot 13 61
slot 14 62
slot 15 63 white
# the end
`

@(test)
a_palette_saves_with_its_comments :: proc(t: ^testing.T) {
	np, problem, ok := ne.parse_palette_file(FILE, "dusk", ne.PALETTE_SLOTS)
	testing.expect(t, ok, problem)
	defer ne.named_palette_destroy(&np)
	text, why, saved := doc_text(np, "dusk", ne.PALETTE_SLOTS)
	testing.expect(t, saved, why)
	testing.expect_value(t, text, FILE)

	np.palette[1] = 9
	delete(np.slots[1])
	np.slots[1] = strings.clone("the sky at dusk")
	text, why, saved = doc_text(np, "dusk", ne.PALETTE_SLOTS)
	testing.expect(t, saved, why)
	testing.expect(t, strings.contains(text, "# the sky\nslot 1 9 the sky at dusk\n"), text)
}

@(test)
a_palette_that_would_not_read_back_is_not_saved :: proc(t: ^testing.T) {
	np, _, _ := ne.parse_palette_file(FILE, "dusk", ne.PALETTE_SLOTS)
	defer ne.named_palette_destroy(&np)

	// A name with a # would come back as a name and a comment.
	delete(np.slots[2])
	np.slots[2] = strings.clone("grass # wet")
	_, why, saved := doc_text(np, "dusk", ne.PALETTE_SLOTS)
	testing.expect(t, !saved)
	testing.expect(t, strings.contains(why, "slot 2's name"), why)
	delete(np.slots[2])
	np.slots[2] = strings.clone("grass")

	// An EGA number past 63 is not a colour the card has.
	np.palette[3] = 64
	_, why, saved = doc_text(np, "dusk", ne.PALETTE_SLOTS)
	testing.expect(t, !saved)
	testing.expect(t, strings.contains(why, "not an EGA colour"), why)
	np.palette[3] = 3

	// The file's name and the palette's must agree.
	_, why, saved = doc_text(np, "dawn", ne.PALETTE_SLOTS)
	testing.expect(t, !saved)
	testing.expect(t, strings.contains(why, "dusk.palette") || strings.contains(why, "dawn"), why)

	// The game's sixteen: no fewer.
	np.size = 15
	_, why, saved = doc_text(np, "dusk", ne.PALETTE_SLOTS)
	testing.expect(t, !saved)
	testing.expect(t, strings.contains(why, "missing"), why)
}

@(test)
a_slot_name_typed_with_two_spaces_saves :: proc(t: ^testing.T) {
	np, _, _ := ne.parse_palette_file(FILE, "dusk", ne.PALETTE_SLOTS)
	defer ne.named_palette_destroy(&np)
	name := slot_name("  the  sky\tat dusk ")
	testing.expect_value(t, name, "the sky at dusk")
	delete(np.slots[1])
	np.slots[1] = strings.clone(name)
	_, why, saved := doc_text(np, "dusk", ne.PALETTE_SLOTS)
	testing.expect(t, saved, why)
}

@(test)
a_new_palette_is_the_cards_own :: proc(t: ^testing.T) {
	np := card("fresh", ne.PALETTE_SLOTS)
	defer ne.named_palette_destroy(&np)
	testing.expect_value(t, np.palette, ne.PALETTE_DEFAULT)
	text, why, ok := doc_text(np, "fresh", ne.PALETTE_SLOTS)
	testing.expect(t, ok, why)
	// A new card names no slot: the names are the game's to give.
	testing.expect(t, strings.contains(text, "slot 6 20\n"), text)
}

// In a game that keeps slots for its boxes (game.limits, `kept`), a new
// palette starts with them, and one that breaks them is never saved.
@(test)
a_palette_that_breaks_the_kept_slots_is_not_saved :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", fmt.tprintf("nart_kept_%v_*", os.get_pid()), context.allocator)
	testing.expect(t, err == nil)
	defer delete(dir)
	defer os.remove_all(dir)
	os.make_directory(fmt.tprintf("%v/assets", dir))
	limits := fmt.tprintf("%v/assets/game.limits", dir)
	testing.expect(t, ne.write_data_file(limits, "pixel_limit 4\npalette_limit 6\nkept paper 13 55\n"))
	path := fmt.tprintf("%v/assets/fresh.palette", dir)
	e: Editor
	open(&e, path)
	defer close(&e)
	testing.expect_value(t, e.doc.palette[13], 55)
	status: ui.Status
	defer ui.status_destroy(&status)
	testing.expect(t, save(&e, &status), status.text)
	e.doc.palette[13] = 61
	testing.expect(t, !save(&e, &status))
	testing.expect(t, strings.contains(status.text, "not saved: slot 13 is EGA 61; game.limits keeps slot 13 for the boxes' paper as EGA 55"), status.text)
	text, _ := ne.read_data_file(path, context.temp_allocator)
	testing.expect(t, strings.contains(text, "slot 13 55\n"), text)
}

// No colour twice (20 Dec 2026): a palette that shows a colour in two
// slots is never saved, and the editor says why in the load's words; a new
// palette in a game whose kept slots show one of the card's colours gives
// the other slot its own.
@(test)
a_palette_that_shows_a_colour_twice_is_not_saved :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", fmt.tprintf("nart_twice_%v_*", os.get_pid()), context.allocator)
	testing.expect(t, err == nil)
	defer delete(dir)
	defer os.remove_all(dir)
	os.make_directory(fmt.tprintf("%v/assets", dir))
	limits := fmt.tprintf("%v/assets/game.limits", dir)
	testing.expect(t, ne.write_data_file(limits, "pixel_limit 4\npalette_limit 6\nkept paper 13 1\n"))
	path := fmt.tprintf("%v/assets/fresh.palette", dir)
	e: Editor
	open(&e, path)
	defer close(&e)
	testing.expect_value(t, e.doc.palette[13], 1)
	testing.expect(t, e.doc.palette[1] != 1)
	status: ui.Status
	defer ui.status_destroy(&status)
	testing.expect(t, save(&e, &status), status.text)
	e.doc.palette[9] = e.doc.palette[2]
	testing.expect(t, !save(&e, &status))
	testing.expect(t, strings.contains(status.text, "not saved: line 12: slot 9 is EGA 2, as slot 2 is (line 5): a palette shows each colour once"), status.text)
	text, _ := ne.read_data_file(path, context.temp_allocator)
	testing.expect(t, strings.contains(text, "slot 9 57\n"), text)
}

// The game's default is a base (fix round 1): saved only if it shows each
// colour once with every light's kept slots set in, as the game holds it. A
// new palette named for a light is that light's.
@(test)
the_default_is_saved_only_as_a_base :: proc(t: ^testing.T) {
	dir, err := os.make_directory_temp("", fmt.tprintf("nart_base_%v_*", os.get_pid()), context.allocator)
	testing.expect(t, err == nil)
	defer delete(dir)
	defer os.remove_all(dir)
	os.make_directory(fmt.tprintf("%v/assets", dir))
	limits := fmt.tprintf("%v/assets/game.limits", dir)
	testing.expect(t, ne.write_data_file(limits, "pixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n"))
	path := fmt.tprintf("%v/assets/default.palette", dir)
	e: Editor
	open(&e, path)
	defer close(&e)
	testing.expect_value(t, e.doc.palette[6], 20)
	testing.expect(t, e.doc.palette[1] != 1 && e.doc.palette[4] != 4) // a base: night's and sunset's rule avoided
	testing.expect(t, strings.has_prefix(e.made, "new palette: a base"), e.made)
	status: ui.Status
	defer ui.status_destroy(&status)
	testing.expect(t, save(&e, &status), status.text)
	e.doc.palette[4] = 4 // red: clean by day, a repeat at sunset
	testing.expect(t, !save(&e, &status))
	testing.expect(t, strings.contains(status.text, "not saved: the default under a close-up, a card or a cut shot at sunset: default.palette, with sunset's kept slots set in: line 7: slot 4 is EGA 4, which game.limits keeps in slot 6 for the boxes' rule at sunset (its line 3): a palette shows each colour once"), status.text)

	night_path := fmt.tprintf("%v/assets/yard.night.palette", dir)
	n: Editor
	open(&n, night_path)
	defer close(&n)
	testing.expect_value(t, n.doc.palette[6], 1)
	testing.expect(t, n.doc.palette[1] != 1)
	testing.expect_value(t, n.doc.palette[4], 4) // sunset's rule: not a night palette's business
	testing.expect(t, strings.has_prefix(n.made, "new palette: night's"), n.made)
	testing.expect(t, save(&n, &status), status.text)
}
