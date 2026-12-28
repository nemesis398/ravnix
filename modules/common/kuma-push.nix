# Shell text that sends a beat to an Uptime Kuma push monitor, shared by the
# host's monitoring (./monitoring-scripts.nix) and the workbench's syncs
# (../workbench/secret-file.nix). Both parts work on $url, the push URL,
# whose last part is the monitor's token: it goes to curl as configuration on
# standard input, never as an argument, which every process of the host could
# read in /proc, and no message shows it. curl has to be on the PATH.
#
# Not a module: it is imported as it is. Neither text ends with a line break.
{
  # Exits with status 1 unless $url is a push URL. source is what the message
  # calls its origin, as text inside double quotes of the shell.
  checkUrl = source: ''
    # One line, no blank, no quote and no backslash, which curl's
    # configuration would read as the end of the value or an escape, and
    # no query or fragment: Kuma shows the URL with its own query
    # (?status=up&msg=OK&ping=), whose status the beat's would follow,
    # and Kuma would read the two as a list, not as up.
    if [[ $url == *[[:space:]\"\\?#]* || ! $url =~ ^https?://[^/]+/. ]]; then
      echo "${source} is no push URL (https://HOST/api/push/TOKEN, on one line, without the ?status=... Kuma shows after it); the value is not shown" >&2
      exit 1
    fi'';

  # push STATUS MESSAGE sends one beat and returns curl's status.
  push = ''
    # -q first: no ~/.curlrc, whose `verbose` would print the URL, token
    # and all, to the journal.
    push() {
      printf 'url = "%s"\n' "$url" |
        curl -q -fsS --max-time 20 -o /dev/null --retry 2 --retry-delay 3 \
          --get --data-urlencode "status=$1" --data-urlencode "msg=$2" -K -
    }'';
}
