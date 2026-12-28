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

  # push STATUS MESSAGE sends one beat and returns curl's status, and 22, as
  # curl does for a 4xx, for any other answer than a 2xx. limits is curl's
  # options for how long it may take and how often it tries.
  push = limits: ''
    # -q first: no ~/.curlrc, whose `verbose` would print the URL, token
    # and all, to the journal. --globoff: curl would read [ ] { } in the URL
    # as patterns, and shows the whole URL when they do not close.
    push() {
      local code
      code=$(printf 'url = "%s"\n' "$url" |
        curl -q -fsS --globoff ${limits} -o /dev/null -w '%{http_code}' \
          --get --data-urlencode "status=$1" --data-urlencode "msg=$2" -K -) || return
      # A redirect, which curl neither follows nor calls a failure.
      if [[ $code != 2?? ]]; then
        echo "the push URL answered $code, not with a success" >&2
        return 22
      fi
    }'';
}
