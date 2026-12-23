#!/bin/zsh
# open.sh NAME [new] [chinese] [long] [trouble] [away|slow|silent|euro|servers]: opens a hidden copy of the app with a data folder of its own; "new" begins with an
# empty one, "long" opens the test market whose NVDA expiry of Jan 15 has 165 strikes, "trouble" the day on which IBKR refuses cancels.
# away, slow, silent, euro, servers: a start without a connection (README.md).
# open.sh real-NAME gateway [chinese]: on the IB Gateway that the person at this Mac has set in Keel, reading only (README.md). Coordinator only.
H=${0:A:h:h:h:h}/.build/hand; n=$1; F=$H/run/$n; shift
real=0; [[ " $* " == *" gateway "* ]] && real=1
if (( real )) || [[ $n == real-* ]]; then
  [[ $n =~ '^real-[A-Za-z0-9]+$' ]] && (( real )) || { print "a copy on a real IB Gateway is called real-NAME and is opened with the word gateway; no other copy is"; exit 1 }
  for w in $@; do [[ $w == (gateway|chinese) ]] || { print "gateway goes only with chinese"; exit 1 }; done
fi
D=$H; [[ -L $H/run ]] && { D=$(readlink $H/run)/_app; F=$(readlink $H/run)/$n }   # all of it lies on the inner disk (prepare.sh)
[[ -x $D/Keel.app/Contents/MacOS/KeelApp ]] || { print "no app yet: run prepare.sh"; exit 1 }
if (( real )) && [[ -e $F/home && ! -e $F/real ]]; then print "$n was used by a simulated copy: take another name"; exit 1; fi
[[ -f $F/pid ]] && kill -0 $(<$F/pid) 2>/dev/null && { print "$n is already open"; exit 0 }
[[ " $* " == *" new "* ]] && rm -rf $F/home; mkdir -p $F/home; rm -f $F/ask $F/answer $F/pid
A=(); [[ " $* " == *" chinese "* ]] && A=(--args -AppleLanguages '(zh-Hans)')
if (( real )); then
  : > $F/real; chmod 700 $F $F/home
  python3 -I ${0:A:h}/real.py prepare "${KEEL_HAND_PERSON:-$HOME}" $F/home || exit 1   # KEEL_HAND_PERSON: an invented person, for trying this script
fi
M=(); (( real )) && M=(--env KEEL_READ_ONLY=1 --env KEEL_HAND_REAL=1); [[ " $* " == *" long "* ]] && M+=(--env KEEL_TEST_MARKET=long-expiry)
for g in away slow silent euro servers; do [[ " $* " == *" $g "* ]] && M+=(--env KEEL_TEST_GATEWAY=$g); done   # how the IB Gateway takes the start
[[ " $* " == *" trouble "* ]] && { (( $#A )) || A=(--args); A+=(--trouble) }   # IBKR refuses cancels and sends warnings
open -g -n $M --env DYLD_INSERT_LIBRARIES=$D/hand.dylib --env KEEL_HAND=$F --env CFFIXED_USER_HOME=$F/home --stdout $F/out.log --stderr $F/err.log $D/Keel.app $A
for i in {1..80}; do
  sleep 0.25
  for p in $(pgrep -f "$D/Keel.app/Contents/MacOS/KeelApp"); do
    ps -E -o command= -p $p 2>/dev/null | grep -q "KEEL_HAND=$F " && print $p > $F/pid && break 2
  done
done
[[ -f $F/pid ]] && print "$n is open (process $(<$F/pid))" || { print "it did not open"; if (( real )); then head -5 $F/err.log | python3 -I ${0:A:h}/real.py clean $F/home; else head -5 $F/err.log; fi; exit 1 }
