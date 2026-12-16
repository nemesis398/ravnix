# Reading Claude Code instructions in Antigravity

The instructions below were written for Claude Code, and some skills assume
Claude Code's tools. Antigravity calls some of them differently. Read these
names as follows:

| Claude Code | Antigravity |
| --- | --- |
| `Bash` | `run_command` |
| `Read` | `read_file` |
| `Edit` | `edit_file` |
| `Write` | `write_file` |
| `WebSearch` | `search_web` |
| MCP tools (`mcp__SERVER__TOOL`) | `call_mcp_tool` |
| `AskUserQuestion` | `ask_question` |

The question tool is `ask_question`. When an instruction says to ask the
user, use it.

A "subagent" means `invoke_subagent`, with the `Model` `flash_lite`, `flash`
or `pro`. A lead skill's Antigravity reference maps the categories and the
ladder onto those values.

Where a repository has an `AGENTS.md`, that file holds its rules. Where it
has no `AGENTS.md`, read its `CLAUDE.md` for the same purpose.

Some Claude-only things do not exist here: the mods, Claude Docs and
Claude's `/model` picker. When an instruction names one of them, skip it and
continue with the rest.
