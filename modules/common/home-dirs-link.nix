# ravnix-home-dirs LINK TARGET [LINK TARGET ...]: what the home-manager
# activation runs for ravnix.nextcloud.homeDirs (./home-dirs.nix). For each
# pair it makes LINK, a folder of the home such as ~/Documents, a symbolic
# link to TARGET, the folder in the Nextcloud copy that holds the files. The
# Nextcloud clients sync no symbolic link, so the files must live in the copy
# and the home folder points there, never the other way round.
#
# It makes TARGET when it is missing (the sync may not have brought it yet),
# and replaces LINK only when it is not there or is an empty directory. It
# never moves, merges or deletes a file: a LINK that holds anything (a hidden
# file too), a link that points somewhere else, a plain file in its place, or
# a TARGET that is no directory is left as it is, with a WARNING on stderr
# that says what to do, because the activation must not stop over it and
# nothing else tells the user. Move the files into TARGET by hand and switch
# again; the second run links.
#
# Every failure it meets is such a warning and exit 0. The one failure is a
# call that is not pairs of absolute paths (exit 2), which the module never
# makes.
#
# The tests are tests/common/home-dirs.nix.
{ writeShellApplication }:
writeShellApplication {
  name = "ravnix-home-dirs";
  text = ''
    usage() {
      echo "usage: ravnix-home-dirs ABSOLUTE_LINK ABSOLUTE_TARGET [ABSOLUTE_LINK ABSOLUTE_TARGET ...]" >&2
      exit 2
    }
    warn() {
      printf 'ravnix-home-dirs: WARNING: %s\n' "$*" >&2
    }

    # Check every argument before touching anything, so a wrong call changes
    # nothing.
    (($# >= 2 && $# % 2 == 0)) || usage
    for arg in "$@"; do
      # An absolute path only, so that nothing can be read as an option.
      [[ $arg == /?* ]] || usage
    done

    while (($# > 0)); do
      link=$1 target=$2
      shift 2

      if [[ -e $target || -L $target ]] && [[ ! -d $target ]]; then
        warn "$target is not a directory, so $link is not linked to it."
        continue
      fi
      if ! reason=$(mkdir -p -- "$target" 2>&1); then
        warn "could not make $target ($reason), so $link is not linked to it."
        continue
      fi

      if [[ -L $link ]]; then
        # Done when it reaches the same directory, however the link is
        # written.
        if [[ -d $link ]] && [[ $(cd -- "$link" && pwd -P) == "$(cd -- "$target" && pwd -P)" ]]; then
          continue
        fi
        warn "$link is a link to $(readlink -- "$link"), not to $target; it is left as it is. Remove it and switch again to link it."
        continue
      fi

      if [[ -d $link ]]; then
        if [[ -n $(find "$link" -mindepth 1 -maxdepth 1 -print -quit 2>&1) ]]; then
          warn "$link holds files, so it is not linked to $target. Move them into $target, remove the empty $link and switch again."
          continue
        fi
        if ! reason=$(rmdir -- "$link" 2>&1); then
          warn "could not remove the empty $link ($reason), so it is not linked to $target."
          continue
        fi
      elif [[ -e $link ]]; then
        warn "$link is a file, not a directory, so it is not linked to $target; it is left as it is."
        continue
      fi

      # -T: never make the link inside a directory that appeared meanwhile.
      if ! reason=$(ln -sT -- "$target" "$link" 2>&1); then
        warn "could not link $link to $target ($reason)."
      fi
    done
  '';
}
