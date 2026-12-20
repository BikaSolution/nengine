package nengine

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"

// No colour twice in a palette (20 Dec 2026): the load refuses a
// palette that shows one EGA colour in two slots, naming both slots and
// their lines, and the kept role and light when a kept slot is one of them.

@(private = "file")
unique_folder :: proc(t: ^testing.T) -> string {
	tmp, err := os.temp_directory(context.temp_allocator)
	testing.expect(t, err == nil)
	dir, err2 := os.make_directory_temp(tmp, fmt.tprintf("nengine_unique_%v_*", os.get_pid()), context.temp_allocator)
	testing.expect(t, err2 == nil)
	return dir
}

@(private = "file")
unique_write :: proc(t: ^testing.T, dir, name: string, p: Palette) -> string {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "palette %v\n", name)
	for i in 0 ..< 16 do fmt.sbprintf(&b, "slot %v %v\n", i, p[i])
	path := fmt.tprintf("%v/%v.palette", dir, name)
	testing.expect(t, os.write_entire_file(path, transmute([]u8)strings.to_string(b)) == nil)
	return path
}

@(test)
a_palette_that_shows_a_colour_twice_is_refused :: proc(t: ^testing.T) {
	dir := unique_folder(t)
	defer os.remove_all(dir)
	a: Assets
	defer assets_destroy(&a)
	defer for p in a.palette_problems do delete(p)

	// The card's own sixteen: each once.
	testing.expect(t, assets_load_palette(&a, unique_write(t, dir, "card", PALETTE_DEFAULT)))
	// Slot 9 shows blue, as slot 1 does.
	twice := PALETTE_DEFAULT
	twice[9] = 1
	path := unique_write(t, dir, "twice", twice)
	testing.expect(t, !assets_load_palette(&a, path))
	testing.expect(t, "twice" not_in a.palettes)
	testing.expect_value(t, len(a.palette_problems), 1)
	if len(a.palette_problems) == 1 {
		testing.expect_value(t, a.palette_problems[0], fmt.tprintf("%v: line 11: slot 9 is EGA 1, as slot 1 is (line 3): a palette shows each colour once", path))
	}

	// A kept slot: night's rule is EGA 1, and slot 1 is left blue.
	lim, problem, ok := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\n")
	testing.expect(t, ok, problem)
	a.limits = lim
	night := PALETTE_DEFAULT
	night[6] = 1
	path = unique_write(t, dir, "night", night)
	testing.expect(t, !assets_load_palette(&a, path))
	testing.expect_value(t, len(a.palette_problems), 2)
	if len(a.palette_problems) == 2 {
		testing.expect_value(t, a.palette_problems[1], fmt.tprintf("%v: line 3: slot 1 is EGA 1, which game.limits keeps in slot 6 for the boxes' rule at night (its line 3): a palette shows each colour once", path))
	}
	night[1] = 9 // blue's slot given a colour of its own
	testing.expect(t, assets_load_palette(&a, unique_write(t, dir, "night_fixed", night)))

	// Two kept slots with one colour in a light: every palette of it repeats.
	_, problem2, ok2 := parse_limits_file("pixel_limit 4\npalette_limit 6\nkept rule 6 day 20 sunset 4 night 1 sunrise 20\nkept caption 14 day 62 sunset 46 night 1 sunrise 62\n")
	testing.expect(t, !ok2)
	testing.expect_value(t, problem2, "line 4: kept caption 14: EGA 1 at night is the rule's too (line 3): a palette shows each colour once")
}
