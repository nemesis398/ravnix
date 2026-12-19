# ravnix-raw-send HERE THERE: on the laptop, keeps this machine's conversations
# in HERE and hands them to the server, into its directory THERE
# (modules/glue/raw.nix). They are masked before they leave. rsync sends what
# the server lacks, so a run while the server is away loses nothing: the next
# one sends it. That is no failure, since the laptop roams, until it lasts a week:
# then a key or an address is wrong.
here=$1 there=$2
status=0
ravnix-raw capture --out "$here" || status=$?
if [ ! -d "$here" ]; then
  exit "$status"
fi
# Its time says when the server was last reached.
reached=$here.reached
[ -e "$reached" ] || touch "$reached"
if ! ssh -o BatchMode=yes -o ConnectTimeout=10 ravnix-server true; then
  echo "the server is away; its copy waits for the next run"
  if [ -n "$(find "$reached" -mtime +6)" ]; then
    echo "the server has not been reached for a week" >&2
    exit 1
  fi
  exit "$status"
fi
touch "$reached"
rsync --recursive --times --mkpath --chmod=D700,F600 --exclude='*.part' \
  --rsync-path='umask 077; rsync' -e 'ssh -o BatchMode=yes -o ConnectTimeout=10' \
  "$here/" "ravnix-server:$there/" || status=$?
exit "$status"
