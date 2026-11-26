# ravnix's own skills (claude/skills/), now that the ones from an earlier
# setup live in galdr:
#   - every value a skill's Markdown names ({{KEY}}) is a row of the key
#     table in claude/skills/README.md, and every row is named by a skill,
#     so the table and the skills cannot drift apart;
#   - every skill's SKILL.md carries its directory's name;
#   - none of the skills galdr took over is back.
{ pkgs, lib, ... }:
let
  src = lib.fileset.toSource {
    root = ../../claude/skills;
    fileset = ../../claude/skills;
  };
in
pkgs.runCommand "claude-skills"
  {
    inherit src;
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gnused
      pkgs.ripgrep
    ];
  }
  ''
    cp -r "$src" skills
    status=0
    fail() { echo "FAIL: $*"; status=1; }

    echo "==> the key table of claude/skills/README.md"
    rg -o --no-filename '[{][{]([A-Za-z0-9_.-]+)[}][}]' -r '$1' skills/*/ --glob '*.md' \
      | grep -v '^ravnix\.' | sort -u > named
    # The table's rows: a line that starts with | `KEY` |, KEY a dotted path.
    sed -n 's/^| `\([A-Za-z0-9_]*[.][A-Za-z0-9_.]*\)` |.*/\1/p' skills/README.md | sort -u > table
    [ -s named ] || fail "no skill names a value; the table check would check nothing"
    while read -r key; do
      grep -qxF "$key" table || fail "{{$key}} is named, and the README's table has no row for it"
    done < named
    while read -r key; do
      grep -qxF "$key" named || fail "the README's table lists $key, which no skill names"
    done < table

    echo "==> names"
    for skill in skills/*/; do
      name=$(basename "$skill")
      head -5 "$skill/SKILL.md" | grep -qx "name: $name" || fail "$skill/SKILL.md is not named $name"
    done

    echo "==> galdr's skills stay galdr's"
    for name in ai-memory conscience conventional-commits handoff journal mimir prose simplify-changes; do
      [ ! -e "skills/$name" ] || fail "claude/skills/$name is back; galdr's leaf installs it"
    done

    [ "$status" = 0 ]
    touch "$out"
  ''
