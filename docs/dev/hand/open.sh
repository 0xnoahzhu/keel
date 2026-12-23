#!/bin/zsh
# open.sh NAME [new] [chinese]: opens a hidden copy of the app with a data folder of its own; "new" begins with an empty one.
H=${0:A:h:h:h:h}/.build/hand; n=$1; F=$H/run/$n; shift
[[ -L $H/run ]] && { mkdir -p $(readlink $H/run); F=$(readlink $H/run)/$n }   # what the app is told lies on the inner disk (prepare.sh)
[[ -x $H/Keel.app/Contents/MacOS/KeelApp ]] || { print "no app yet: run prepare.sh"; exit 1 }
[[ -f $F/pid ]] && kill -0 $(<$F/pid) 2>/dev/null && { print "$n is already open"; exit 0 }
[[ " $* " == *" new "* ]] && rm -rf $F/home; mkdir -p $F/home; rm -f $F/ask $F/answer $F/pid
A=(); [[ " $* " == *" chinese "* ]] && A=(--args -AppleLanguages '(zh-Hans)')
open -g -n --env DYLD_INSERT_LIBRARIES=$H/hand.dylib --env KEEL_HAND=$F --env CFFIXED_USER_HOME=$F/home --stdout $F/out.log --stderr $F/err.log $H/Keel.app $A
for i in {1..80}; do
  sleep 0.25
  for p in $(pgrep -f "$H/Keel.app/Contents/MacOS/KeelApp"); do
    ps -E -o command= -p $p 2>/dev/null | grep -q "KEEL_HAND=$F " && print $p > $F/pid && break 2
  done
done
[[ -f $F/pid ]] && print "$n is open (process $(<$F/pid))" || { print "it did not open"; head -5 $F/err.log; exit 1 }
