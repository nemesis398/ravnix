# shellcheck shell=bash
# A pinentry that speaks just enough Assuan for rbw: it greets with OK,
# answers GETPIN with the master password, and every other command with OK.
# The test substitutes @password@ (shell-quoted) before it installs this.
password=@password@
echo "OK stub"
while IFS= read -r line; do
  case $line in
    GETPIN*) printf 'D %s\nOK\n' "$password" ;;
    BYE*) echo OK; exit 0 ;;
    *) echo OK ;;
  esac
done
