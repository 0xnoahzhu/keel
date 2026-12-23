#!/bin/zsh
# make.sh <empty folder>: builds the ten sounds of Keel again from nothing, 48 kHz, 24 bit, stereo. Plays nothing. Needs swiftc.
set -e; here="${0:A:h}"; to="${1:?name an empty folder}"; mkdir -p "$to"; to="${to:A}"
swiftc -O "$here/lock/engine.swift" "$here/lock/main.swift" -o "$to/make-lock" && "$to/make-lock" "$to"
swiftc -O "$here/strokes/kit.swift" "$here/strokes/main.swift" -o "$to/make-strokes" && "$to/make-strokes" "$to"
