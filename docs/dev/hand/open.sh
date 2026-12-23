#!/bin/zsh
# open.sh NAME [new] [chinese] [long] [trouble] [away|slow|silent|euro|servers]: opens a hidden copy of the app with a data folder of its own; "new" begins with an
# empty one, "long" opens the test market whose NVDA expiry of Jan 15 has 165 strikes, "trouble" the day on which IBKR refuses cancels.
# away, slow, silent, euro, servers: a start without a connection (README.md).
H=${0:A:h:h:h:h}/.build/hand; n=$1; F=$H/run/$n; shift
D=$H; [[ -L $H/run ]] && { D=$(readlink $H/run)/_app; F=$(readlink $H/run)/$n }   # all of it lies on the inner disk (prepare.sh)
[[ -x $D/Keel.app/Contents/MacOS/KeelApp ]] || { print "no app yet: run prepare.sh"; exit 1 }
[[ -f $F/pid ]] && kill -0 $(<$F/pid) 2>/dev/null && { print "$n is already open"; exit 0 }
[[ " $* " == *" new "* ]] && rm -rf $F/home; mkdir -p $F/home; rm -f $F/ask $F/answer $F/pid
A=(); [[ " $* " == *" chinese "* ]] && A=(--args -AppleLanguages '(zh-Hans)')
M=(); [[ " $* " == *" long "* ]] && M=(--env KEEL_TEST_MARKET=long-expiry)
for g in away slow silent euro servers; do [[ " $* " == *" $g "* ]] && M+=(--env KEEL_TEST_GATEWAY=$g); done   # how the IB Gateway takes the start
[[ " $* " == *" trouble "* ]] && { (( $#A )) || A=(--args); A+=(--trouble) }   # IBKR refuses cancels and sends warnings
open -g -n $M --env DYLD_INSERT_LIBRARIES=$D/hand.dylib --env KEEL_HAND=$F --env CFFIXED_USER_HOME=$F/home --stdout $F/out.log --stderr $F/err.log $D/Keel.app $A
for i in {1..80}; do
  sleep 0.25
  for p in $(pgrep -f "$D/Keel.app/Contents/MacOS/KeelApp"); do
    ps -E -o command= -p $p 2>/dev/null | grep -q "KEEL_HAND=$F " && print $p > $F/pid && break 2
  done
done
[[ -f $F/pid ]] && print "$n is open (process $(<$F/pid))" || { print "it did not open"; head -5 $F/err.log; exit 1 }
