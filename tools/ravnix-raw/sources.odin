// The two sources: the records of Claude Code and of agy, one JSON object on
// each line.
package ravnix_raw

import "core:encoding/json"
import "core:strings"

Read_Record :: proc(talk: ^Talk, record: json.Value)

// read_talk tells the conversation of a source. What it keeps is in
// context.allocator; each record is in the temporary one, for its line only.
read_talk :: proc(text: string, read: Read_Record) -> Talk {
	talk := Talk {
		text = strings.builder_make(),
	}
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		if strings.trim_space(line) == "" {
			continue
		}
		free_all(context.temp_allocator)
		record, err := json.parse_string(line, .JSON, false, context.temp_allocator)
		_, is_object := record.(json.Object)
		if err != nil || !is_object {
			// The last line may be one that is being written.
			talk.unreadable += int(rest != "")
			continue
		}
		read(&talk, record)
		if talk.headless {
			break
		}
	}
	free_all(context.temp_allocator)
	return talk
}

claude_record :: proc(talk: ^Talk, record: json.Value) {
	if text_of(record, "entrypoint") == "sdk-cli" {
		talk.headless = true
		return
	}
	stamp := text_of(record, "timestamp")
	if talk.directory == "" {
		talk.directory = strings.clone(text_of(record, "cwd"))
	}
	switch text_of(record, "type") {
	case "ai-title":
		talk.title = strings.clone(text_of(record, "aiTitle"))
	case "assistant":
		blocks, _ := field(field(record, "message"), "content").(json.Array)
		for block in blocks {
			switch text_of(block, "type") {
			case "text":
				say(talk, .Agent, stamp, text_of(block, "text"))
			case "tool_use":
				// A dialog is told with its answer.
				if name := text_of(block, "name"); name != "AskUserQuestion" {
					tool_call(talk, stamp, name, field(block, "input"))
				}
			}
		}
	case "user":
		if asked, is_dialog := field(record, "toolUseResult").(json.Object); is_dialog {
			dialog(talk, stamp, asked)
		}
		if !is_typed(record) {
			return
		}
		content := field(field(record, "message"), "content")
		if text, is_text := content.(json.String); is_text {
			say(talk, .User, stamp, typed_text(text))
		}
		blocks, _ := content.(json.Array)
		for block in blocks {
			if text_of(block, "type") == "text" {
				say(talk, .User, stamp, typed_text(text_of(block, "text")))
			}
		}
	}
}

// dialog tells the questions of a dialog and what the user chose: that is
// tool output in the source, and it is where the user decides.
dialog :: proc(talk: ^Talk, stamp: string, asked: json.Object) {
	answers, answered := asked["answers"].(json.Object)
	if !answered {
		return
	}
	questions, _ := asked["questions"].(json.Array)
	for q in questions {
		question := text_of(q, "question")
		answer, _ := answers[question].(json.String)
		if answer == "" {
			continue
		}
		note(talk, .User, stamp, "Asked", question)
		note(talk, .User, stamp, "Answered", answer)
		if notes := text_of(field(asked["annotations"], question), "notes"); notes != "" {
			note(talk, .User, stamp, "Noted", notes)
		}
		talk.messages += 1
	}
}

// is_typed says whether a person wrote the message. Claude Code files its own
// under the user too: skills, hooks, notices, summaries. Without an origin
// only what a person can type at the prompt counts, or a string with no tag.
is_typed :: proc(record: json.Value) -> bool {
	if is_set(record, "isMeta") || is_set(record, "isCompactSummary") || is_set(record, "isSidechain") {
		return false
	}
	if origin := field(record, "origin"); origin != nil {
		return text_of(origin, "kind") == "human"
	}
	content := field(field(record, "message"), "content")
	text, is_text := content.(json.String)
	if !is_text {
		return false // such as the notice that the user interrupted the agent
	}
	if !strings.has_prefix(text, "<") {
		return true
	}
	for tag in ([?]string{"<bash-input>", "<command-name>", "<command-message>", "<pasted_content"}) {
		if strings.has_prefix(text, tag) {
			return true
		}
	}
	return false
}

// typed_text is a message as the user typed it.
typed_text :: proc(text: string) -> string {
	if strings.has_prefix(text, "<bash-input>") {
		return strings.concatenate({"! ", between(text, "bash-input")}, context.temp_allocator)
	}
	if name := between(text, "command-name"); name != "" && strings.has_prefix(text, "<command-") {
		return strings.join({name, strings.trim_space(between(text, "command-args"))}, " ", context.temp_allocator)
	}
	OPEN :: "<system-reminder>"
	CLOSE :: "</system-reminder>"
	kept := text
	for {
		start := strings.index(kept, OPEN)
		if start < 0 {
			return kept
		}
		end := strings.index(kept[start:], CLOSE)
		if end < 0 {
			return kept
		}
		kept = strings.concatenate({kept[:start], kept[start + end + len(CLOSE):]}, context.temp_allocator)
	}
}

agy_record :: proc(talk: ^Talk, record: json.Value) {
	stamp := text_of(record, "created_at")
	switch text_of(record, "type") {
	case "USER_INPUT":
		if text_of(record, "source") != "USER_EXPLICIT" {
			return
		}
		content := text_of(record, "content")
		request := strings.trim_space(between(content, "USER_REQUEST"))
		if request == "" {
			request = content
		}
		if talk.title == "" {
			first, _, _ := strings.partition(request, "\n")
			talk.title = strings.clone(first)
		}
		say(talk, .User, stamp, request)
	case "PLANNER_RESPONSE":
		say(talk, .Agent, stamp, text_of(record, "content"))
		calls, _ := field(record, "tool_calls").(json.Array)
		for call in calls {
			tool_call(talk, stamp, text_of(call, "name"), field(call, "args"))
		}
	}
}
