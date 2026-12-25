#!/bin/sh
# A stand-in for searx that never answers. It writes the id of its child, which
# must not outlive it, into searx-child beside the link.
sleep 60 &
echo "$!" >"${0%/*}/searx-child"
wait
