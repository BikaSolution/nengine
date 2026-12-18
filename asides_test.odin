package nengine

import "core:strings"
import "core:testing"

@(test)
parentheticals_are_the_outermost_brackets :: proc(t: ^testing.T) {
	got := parentheticals("(a) b (c (d)) e) (f")
	testing.expect_value(t, len(got), 3)
	if len(got) == 3 {
		testing.expect_value(t, got[0], "(a)")
		testing.expect_value(t, got[1], "(c (d))")
		testing.expect_value(t, got[2], "(f") // unclosed: to the end
	}
	testing.expect_value(t, len(parentheticals("No brackets.")), 0)
}

@(private = "file")
ASIDE_RULES := [?]Aside_Rule {
	{name = "the player", pattern = `\bthe player\b`},
	{name = "an act", pattern = `\bAct (I|II|III|IV|V)\b`},
	{name = "is true", pattern = `\bis true\b`, fold = true},
}

@(test)
asides_are_found_in_stage_directions_only :: proc(t: ^testing.T) {
	shown := [?]Shown_Text {
		{"one", "OTTO: (and the player should file this) Six."},
		{"two", "The player is not in brackets, so this is speech."},
		{"three", "(It Is True, and it steers.)"},
		{"four", "(writing) Act IV, she writes, outside the brackets."},
		{"five", "(quietly) Seen at the post (and this is Act IV's)."},
		{"six", "(and the player will never see his face do that)"},
	}
	allow := [?]string{"will never see his face", "a line that was cut long ago"}
	found, stale, problem := find_asides(shown[:], ASIDE_RULES[:], allow[:])
	testing.expect_value(t, problem, "")
	testing.expect_value(t, len(found), 3)
	if len(found) == 3 {
		testing.expect_value(t, found[0].from, "one")
		testing.expect_value(t, found[0].rule, "the player")
		testing.expect_value(t, found[0].aside, "(and the player should file this)")
		testing.expect_value(t, found[1].from, "three") // either case, with fold
		testing.expect_value(t, found[2].from, "five")
		testing.expect_value(t, found[2].aside, "(and this is Act IV's)")
	}
	// The entry that named nothing is stale; the one that named "six" is not.
	testing.expect_value(t, len(stale), 1)
	if len(stale) == 1 do testing.expect_value(t, stale[0], "a line that was cut long ago")
	// A rule that does not compile says which.
	bad := [?]Aside_Rule{{name = "broken", pattern = `(unclosed`}}
	_, _, problem = find_asides(shown[:], bad[:], nil)
	testing.expect(t, strings.contains(problem, "broken"), problem)
}

@(private = "file")
SHOWN_NODES :: `### A2.GT.SPEECH · The gate
MOORE: (and the player must remember it) Two gates.
>> Ask
    ADA: (writing, Act II) One key.
After, whichever:
(He goes.)
`

@(private = "file")
SHOWN_SCENE :: `scene gate
desc The gate (and the player's way in).
obj padlock pos=10,10
text padlock A padlock (Act III's).
on padlock open A padlock (is true).
scenery wire The wire (Solution A).
`

@(private = "file")
SHOWN_CUT :: `cut gate_cut scene=gate
cast moore
0.00 moore say (and the player sees) Hello.
1.00 narrate (Act V) Later.
2.00 line A2.GT.SPEECH 1-1
3.00 end
`

@(test)
shown_texts_gather_what_a_world_can_show :: proc(t: ^testing.T) {
	w: World
	defer destroy_world(&w)
	moore := Speaker{name = "Moore"}
	ada := Speaker{name = "Ada"}
	speakers := [?]^Speaker{&moore, &ada}
	w.speakers = speakers[:]
	parse_nodes(&w, SHOWN_NODES)
	sc, ok := parse_scene(SHOWN_SCENE, nil)
	testing.expect(t, ok)
	append(&w.scenes, sc)
	// A topic as load_talk leaves one: everything its own.
	topic_lines := make([]Talk_Line, 1)
	topic_lines[0] = {who = &moore, text = strings.clone("(and every word is true) Me.")}
	about := make([]string, 1)
	about[0] = strings.clone("gate")
	append(&w.topics, Topic{who = strings.clone("moore"), only = strings.clone(""), action = strings.clone(""), seen = strings.clone(""), about = about, lines = topic_lines})
	looks := [?]Glance{{look = "post", line = "The post (the player's)."}}
	hosts := [?]Host{{name = "stoat", attention = looks[:]}}
	w.hosts = hosts[:]
	shown := make([dynamic]Shown_Text, context.temp_allocator)
	shown_texts(&w, &shown)
	c, cok := parse_cutscene(SHOWN_CUT)
	testing.expect(t, cok)
	defer cutscene_destroy(&c)
	cut_shown(&c, &shown)
	want := [?]string {
		"node A2.GT.SPEECH, line 1", "node A2.GT.SPEECH, choice 1", "node A2.GT.SPEECH, choice 1 line 1",
		"node A2.GT.SPEECH, after line 1", "talk ask moore gate", "scene gate, desc", "scene gate, padlock",
		"scene gate, on padlock open", "scene gate, scenery wire", "ride stoat, post", "cut gate_cut, 0.00", "cut gate_cut, 1.00",
	}
	for wf in want {
		has := false
		for s in shown do if s.from == wf do has = true
		testing.expectf(t, has, "shown from %q", wf)
	}
	testing.expect_value(t, len(shown), len(want))
	rules := [?]Aside_Rule{{name = "any", pattern = `\b(the player|Act (II|III|V)|is true|Solution A)\b`}}
	found, _, _ := find_asides(shown[:], rules[:], nil)
	// All but the choice's label ("Ask") and the stage direction after.
	testing.expect_value(t, len(found), 10)
}
