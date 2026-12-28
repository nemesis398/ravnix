# Shell text for a unit whose secret is in a file instead of the vault, so
# that it runs while the vault is locked (./unlocked.nix is the other way):
# the app password of a sync (ravnix.nextcloud.passwordFile,
# ravnix.calendar.passwordFile) and the push URL of its beat (heartbeatFile).
#
# Not a module: modules call it as
#   import ./secret-file.nix { inherit lib; }
#   => { read = text; beat = file: text; }
{ lib }:
let
  kuma = import ../common/kuma-push.nix;
  # Shell text one step further in, as it stands inside a function.
  inner = lib.replaceStrings [ "\n" ] [ "\n  " ];
in
{
  # read_secret FILE WHAT sets $secret to the one line of FILE, or says what
  # is wrong with the file and returns 1. It takes only a regular file of the
  # user that nobody else may touch. No message shows the value. stat has to
  # be on the PATH.
  read = ''
    read_secret() {
      local file=$1 what=$2 owner mode lines=()
      secret=""
      if [[ -L $file ]]; then
        echo "$file, the file with $what, is a symbolic link; it has to be a regular file" >&2
        return 1
      elif [[ ! -e $file ]]; then
        echo "$file, the file with $what, is missing" >&2
        return 1
      elif [[ ! -f $file ]]; then
        echo "$file, the file with $what, is no regular file" >&2
        return 1
      elif ! read -r owner mode < <(stat -c '%u %a' -- "$file"); then
        echo "$file, the file with $what, cannot be examined" >&2
        return 1
      elif [[ $owner != "$EUID" ]]; then
        echo "$file, the file with $what, is not owned by the user who runs this" >&2
        return 1
      elif (((8#$mode & 8#077) != 0)); then
        echo "$file, the file with $what, is open to group or others (mode $mode); it needs mode 600" >&2
        return 1
      elif ! mapfile -t lines 2>/dev/null <"$file"; then
        echo "$file, the file with $what, cannot be read" >&2
        return 1
      elif IFS= read -r -d "" _ <"$file"; then
        # Bash holds no NUL byte, so the value would end in front of it.
        echo "$file, the file with $what, has a NUL byte" >&2
        return 1
      elif ((''${#lines[@]} > 1)); then
        echo "$file, the file with $what, has more than one line" >&2
        return 1
      elif [[ ''${lines[0]-} != *[![:space:]]* ]]; then
        echo "$file, the file with $what, is empty" >&2
        return 1
      elif [[ ''${lines[0]} == *[[:cntrl:]]* ]]; then
        echo "$file, the file with $what, has a control character in its line, such as the carriage return of a Windows line break" >&2
        return 1
      fi
      secret=''${lines[0]}
    }
  '';

  # Sends one beat, `up`, to the push URL in the file. It needs read_secret
  # and curl. It never fails: a sync that succeeded stays a success, and the
  # journal says that no beat was sent. A sync that failed must not get here,
  # so that Kuma reports the silence. The unit is active until the beat is
  # over, so it gets 5 s and one try; the next run sends another.
  beat = file: ''
    beat() (
      file=${lib.escapeShellArg file}
      read_secret "$file" "the push URL" || exit 1
      url=$secret
      ${inner (kuma.checkUrl "$file")}
      ${inner (kuma.push "--max-time 5")}
      push up synced || {
        echo "the beat did not reach Uptime Kuma (curl exit $?)" >&2
        exit 1
      }
    )
    beat || echo "the sync succeeded, but no beat was sent to Uptime Kuma" >&2
  '';
}
