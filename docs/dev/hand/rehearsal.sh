#!/bin/zsh
# rehearsal.sh APP FOLDER: puts the mock gateway of a rehearsal (KeelRehearsal, a program beside the app) into FOLDER, from the same
# source as the app that prepare.sh copies there. Called by prepare.sh; APP is the finished app it was given, or nothing.
# `swift build` of the app alone leaves the mock gateway as it was, and a rehearsal then finds an older market than the source has.
set -eu
R=${0:A:h:h:h:h}; B=${KEEL_BIN_DIR:-$R/.build/debug}; M=$B/KeelRehearsal; L=$R/.build/hand/make-rehearsal.log
rm -f "$2/KeelRehearsal"
if [[ -z $1 && $B == $R/.build/debug ]]; then
  # Both from the source as it is now: nothing is built where nothing has changed.
  if ! (cd $R && swift build --disable-sandbox --jobs 4 -Xswiftc -warnings-as-errors --product KeelRehearsal) > $L 2>&1; then
    print "KeelRehearsal could not be built, so there is no rehearsal: ${L#$R/}" >&2; tail -3 $L >&2; exit 0
  fi
  A=$B/KeelApp
else
  rm -f $L
  A=${1:+$1/Contents/MacOS/Keel}; A=${A:-$B/KeelApp}
fi
[[ -x $M ]] || { print "no KeelRehearsal in $B, so there is no rehearsal: build the product KeelRehearsal there" >&2; exit 0 }
# A program that is older than a file it is made of was not built from the source as it is now.
older() {
  local P=$1; shift
  [[ -e $P ]] || return 0
  local N=$(find $R/Sources $R/Package.swift $R/Tests/KeelRehearsal $R/Tests/KeelRehearsalKit -name '*.swift' "$@" -newer $P -print -quit)
  [[ -z $N ]] || print "${P:t} is older than ${N#$R/}: build first, or the app and the mock gateway are not of the same source" >&2
}
older $A -not -path '*/KeelMock/*' -not -path '*/Tests/*'
[[ -s $L && $L -nt $M ]] || older $M -not -path '*/KeelApp/*'
[[ -z $1 ]] || print "KeelRehearsal is of the build in $B: nobody can tell whether the app that was given is, too" >&2
ditto $M "$2/KeelRehearsal"
