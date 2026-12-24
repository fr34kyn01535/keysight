#!/bin/bash
# Builds keysight-cam for the headset, on the headset: camera/build.sh steamos@frame.local
set -e
here=$(dirname "$(readlink -f "$0")")
ssh "$1" 'd=$(mktemp -d) && cat > $d/c.c && gcc -O2 -Wall -Wextra -s -o $d/out $d/c.c 1>&2 && cat $d/out && rm -r $d' < "$here/keysight_cam.c" > "$here/keysight-cam.new"
chmod +x "$here/keysight-cam.new"
mv "$here/keysight-cam.new" "$here/keysight-cam"
