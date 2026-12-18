package nengine

import "core:fmt"
import "core:strings"
import "core:text/regex"

// Builder's asides: a check that nothing the player can be shown holds a
// note the writers meant for the builder.
//
// A stage direction inside a played line is drawn in the box with the line.
// "(and this is the question he will be killed for answering)" on a
// suspect's answer tells the player the case; "(the player should file
// this)" tells them they are in a game. The house rule is that a stage
// direction holds only what somebody standing there could see or hear; what
// the builder needs goes in a `[...]` note (never shown) and a condition in
// the node's header, a bullet's label, or a routing mark (Line_Mark).
//
// The engine gathers what a world can show (shown_texts, cut_shown); the game
// says what a builder's aside looks like (Aside_Rule: a pattern, run on each
// bracketed stage direction alone) and which ones it knows about and has not
// cut yet (the allow-list: a few words of each). find_asides lists every
// stage direction a rule finds that the allow-list does not name, and every
// allow-list entry that named nothing, so a list kept while the writers work
// shrinks as they cut and never hides a new one.
//
//     rules := [?]ne.Aside_Rule{{"the player", `\bthe player\b`}, {"a count", `\bthe only time\b`}}
//     shown := make([dynamic]ne.Shown_Text, context.temp_allocator)
//     ne.shown_texts(&w, &shown)
//     found, stale, problem := ne.find_asides(shown[:], rules[:], ALLOWED[:])

// A builder's aside, as a regular expression (core:text/regex) run on one
// stage direction, brackets and all. `fold` matches either case.
Aside_Rule :: struct {
	name:    string,
	pattern: string,
	fold:    bool,
}

// One thing the player can be shown, and where it came from.
Shown_Text :: struct {
	from: string, // where it is read from: "node A2.X, line 3", "scene hall, table"
	text:  string,
}

// A stage direction a rule found.
Aside :: struct {
	from, text: string,
	aside:       string, // the stage direction, brackets and all
	rule:        string,
}

// Everything a world has read that it can show: every node's lines (above
// and in the branches, and after them) and its choices' labels; every ask and
// show topic's lines; every room's descriptions, objects' LOOK texts, verb
// replies and scenery; every host's glance lines. Appended to `out`;
// temp-allocated.
shown_texts :: proc(w: ^World, out: ^[dynamic]Shown_Text) {
	for id, &n in w.nodes {
		for l, i in n.lines do append(out, Shown_Text{fmt.tprintf("node %v, line %v", id, i + 1), l.text})
		for c, k in n.choices {
			append(out, Shown_Text{fmt.tprintf("node %v, choice %v", id, k + 1), c.label})
			for l, i in c.lines do append(out, Shown_Text{fmt.tprintf("node %v, choice %v line %v", id, k + 1, i + 1), l.text})
		}
		for l, i in n.after do append(out, Shown_Text{fmt.tprintf("node %v, after line %v", id, i + 1), l.text})
	}
	for t in w.topics {
		about := strings.join(t.about, ",", context.temp_allocator)
		for l in t.lines do append(out, Shown_Text{fmt.tprintf("talk %v %v %v", "show" if t.show else "ask", t.who, about), l.text})
	}
	for &sc in w.scenes {
		for s in sc.said do append(out, Shown_Text{fmt.tprintf("scene %v, desc", sc.name), s.text})
		for &o in sc.objects {
			append(out, Shown_Text{fmt.tprintf("scene %v, %v", sc.name, o.name), o.description})
			for on in o.on do append(out, Shown_Text{fmt.tprintf("scene %v, on %v %v", sc.name, o.name, on.verb), on.text})
		}
		for s in sc.scenery do append(out, Shown_Text{fmt.tprintf("scene %v, scenery %v", sc.name, s.name), s.description})
	}
	for h in w.hosts {
		for g in h.attention do append(out, Shown_Text{fmt.tprintf("ride %v, %v", h.name, g.look), g.line})
	}
}

// A cutscene's own words: what its people say and think, and its narration
// (its `line` cues are a node's lines, which shown_texts has). Copied, so the
// cut may go before they are read.
cut_shown :: proc(c: ^Cutscene, out: ^[dynamic]Shown_Text) {
	for q in c.cues {
		#partial switch q.action {
		case .Say, .Think, .Narrate:
			append(out, Shown_Text{fmt.tprintf("cut %v, %.2f", c.name, q.at), strings.clone(q.text, context.temp_allocator)})
		}
	}
}

// The bracketed stage directions in a line, outermost only, each with its
// brackets: "(a) b (c (d))" is "(a)" and "(c (d))". An unclosed one runs to
// the end. Temp-allocated.
parentheticals :: proc(text: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	depth, start := 0, -1
	for i in 0 ..< len(text) {
		switch text[i] {
		case '(':
			if depth == 0 do start = i
			depth += 1
		case ')':
			if depth == 0 do continue
			depth -= 1
			if depth == 0 do append(&out, text[start:i + 1])
		}
	}
	if depth > 0 do append(&out, text[start:])
	return out[:]
}

// Every stage direction in `shown` that a rule finds and no allow-list entry
// names (an entry names a stage direction it is a part of); and every entry
// that named none. `problem` is a rule that does not compile. Temp-allocated.
find_asides :: proc(shown: []Shown_Text, rules: []Aside_Rule, allow: []string) -> (found: []Aside, stale: []string, problem: string) {
	out := make([dynamic]Aside, context.temp_allocator)
	compiled := make([dynamic]regex.Regular_Expression, context.temp_allocator)
	for r in rules {
		flags: regex.Flags = {.No_Capture}
		if r.fold do flags += {.Case_Insensitive}
		re, err := regex.create(r.pattern, flags, context.temp_allocator, context.temp_allocator)
		if err != nil do return nil, nil, fmt.tprintf("rule %q: %q does not compile (%v)", r.name, r.pattern, err)
		append(&compiled, re)
	}
	used := make([]bool, len(allow), context.temp_allocator)
	for s in shown {
		for p in parentheticals(s.text) {
			for &re, k in compiled {
				_, hit := regex.match(re, p, context.temp_allocator, context.temp_allocator)
				if !hit do continue
				allowed := false
				for a, i in allow {
					if a != "" && strings.contains(p, a) {
						used[i] = true
						allowed = true
					}
				}
				if !allowed do append(&out, Aside{s.from, s.text, p, rules[k].name})
				break // one rule is enough to list it, or to use its entry
			}
		}
	}
	gone := make([dynamic]string, context.temp_allocator)
	for a, i in allow do if !used[i] do append(&gone, a)
	return out[:], gone[:], ""
}
