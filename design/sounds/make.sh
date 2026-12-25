#!/bin/zsh
# make.sh <empty folder>: builds the ten sounds of Keel again from nothing, 48 kHz, 24 bit, stereo. Plays nothing. Needs swiftc.
set -e; here="${0:A:h}"; to="${1:?name an empty folder}"; mkdir -p "$to/drawer"; to="${to:A}"
swiftc -O "$here/lock/engine.swift" "$here/lock/main.swift" -o "$to/drawer/make-lock" && "$to/drawer/make-lock" "$to/drawer"
swiftc -O "$here/glass/kit.swift" "$here/glass/voices.swift" "$here/glass/main.swift" -o "$to/make-glass" && "$to/make-glass" "$to" "$to/drawer"
