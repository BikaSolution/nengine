package palette

import ne "../../../"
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
