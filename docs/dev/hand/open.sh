#!/bin/zsh
# open.sh NAME [new] [chinese] [long] [trouble] [hang] [away|slow|silent|euro|servers]: opens a hidden copy of the app with a data folder of its own; "new" begins with an
# empty one, "long" opens the test market whose NVDA expiry of Jan 15 has 165 strikes, "trouble" the day on which IBKR refuses cancels.
# hang: it hangs once for four seconds, five seconds after it has opened (A126).
# away, slow, silent, euro, servers: a start without a connection (README.md).
# open.sh mock-NAME rehearse [orders] [at 2026-12-22T10:30] [new] [chinese] [hang] [noprices|delayed|noprofit|readonly|live|two|euro|old|shut|adjusted] [untyped]: on a mock gateway
# behind a socket of this Mac, reading only without the word orders (README.md, "The rehearsal"). untyped: nobody has typed its address yet.
# open.sh real-NAME gateway [chinese]: on the IB Gateway that the person at this Mac has set in Keel, reading only (README.md). Coordinator only.
H=${0:A:h:h:h:h}/.build/hand; n=$1; F=$H/run/$n; shift
real=0; [[ " $* " == *" gateway "* ]] && real=1
if (( real )) || [[ $n == real-* ]]; then
  [[ $n =~ '^real-[A-Za-z0-9]+$' ]] && (( real )) || { print "a copy on a real IB Gateway is called real-NAME and is opened with the word gateway; no other copy is"; exit 1 }
  for w in $@; do [[ $w == (gateway|chinese) ]] || { print "gateway goes only with chinese"; exit 1 }; done
fi
rehearse=0; untyped=0; at=; W=()   # W: what is different with the mock gateway
if [[ " $* " == *" rehearse "* ]]; then
  rehearse=1
  [[ $n =~ '^mock-[A-Za-z0-9-]+$' ]] || { print "a copy for a rehearsal is called mock-NAME"; exit 1 }
  a=("$@"); set --
  while (( $#a )); do
    case $a[1] in
      rehearse|orders|new|chinese|hang) set -- "$@" $a[1];;
      at) at=${a[2]:-}; [[ $at =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}(:[0-9]{2})?$' ]] || { print "at which moment? 2026-12-22T10:30, New York time"; exit 1 }; shift a;;
      untyped) untyped=1;;
      noprices|delayed|noprofit|readonly|live|two|euro|old|shut|adjusted) W+=($a[1]);;
      *) print "rehearse does not go with $a[1]"; exit 1;;
    esac
    shift a
  done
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
if (( rehearse )); then
  [[ -x $D/KeelRehearsal ]] || { print "no mock gateway yet: run prepare.sh"; exit 1 }
  stays=0   # after quit.sh NAME stay the mock gateway of before is still there, with its orders
  [[ -f $F/gateway.stay && -f $F/gateway.pid && " $* " != *" new "* ]] && [[ "$(ps -o command= -p $(<$F/gateway.pid))" == *"/_app/KeelRehearsal --port-file $F/"* ]] && stays=1
  rm -f $F/gateway.ask $F/gateway.answer
  (( stays )) || rm -f $F/gateway.port $F/gateway.stay
  T=(); [[ -n $at ]] && T=(--at $at)
  if (( stays )); then G=$(<$F/gateway.pid); else
    $D/KeelRehearsal --port-file $F/gateway.port --for $F/pid --stay $F/gateway.stay --ask $F/gateway.ask --answer $F/gateway.answer $T $W > $F/gateway.log 2>&1 < /dev/null &!
    G=$!; print $G > $F/gateway.pid
  fi
  for i in {1..240}; do [[ -f $F/gateway.port ]] && break; kill -0 $G 2>/dev/null || break; sleep 0.25; done
  [[ -f $F/gateway.port ]] || { print "the mock gateway did not start"; head -5 $F/gateway.log; exit 1 }
  P=("${(@f)$(<$F/gateway.port)}"); may=read; [[ " $* " == *" orders "* ]] && may=orders
  if (( untyped )); then print "nobody has typed its address: 127.0.0.1, port $P[1]"
  else python3 -I ${0:A:h}/rehearse.py gateway $F/home $P[1] $may || exit 1; fi
fi
M=(); (( real || rehearse )) || M=(--env KEEL_TEST_SIMULATED=1)   # Keel opens with IB Gateway; only this word opens the simulated market (A112)
(( real )) && M=(--env KEEL_READ_ONLY=1 --env KEEL_HAND_REAL=1); [[ " $* " == *" long "* ]] && M+=(--env KEEL_TEST_MARKET=long-expiry)
if (( rehearse )); then
  if [[ $may == orders ]]; then M+=(--env "KEEL_TEST_REHEARSAL=$P[1] orders"); else M+=(--env KEEL_TEST_REHEARSAL=$P[1] --env KEEL_READ_ONLY=1); fi
  (( $#P > 1 )) && [[ -n $P[2] ]] && M+=(--env KEEL_TEST_CLOCK=$P[2])
fi
for g in away slow silent euro servers; do [[ " $* " == *" $g "* ]] && M+=(--env KEEL_TEST_GATEWAY=$g); done   # how the IB Gateway takes the start
[[ " $* " == *" trouble "* ]] && { (( $#A )) || A=(--args); A+=(--trouble) }   # IBKR refuses cancels and sends warnings
[[ " $* " == *" hang "* ]] && { (( $#A )) || A=(--args); A+=(--hang) }   # a debug build only
open -g -n $M --env DYLD_INSERT_LIBRARIES=$D/hand.dylib --env KEEL_HAND=$F --env CFFIXED_USER_HOME=$F/home --stdout $F/out.log --stderr $F/err.log $D/Keel.app $A
for i in {1..80}; do
  sleep 0.25
  for p in $(pgrep -f "$D/Keel.app/Contents/MacOS/KeelApp"); do
    ps -E -o command= -p $p 2>/dev/null | grep -q "KEEL_HAND=$F " && print $p > $F/pid && break 2
  done
done
rm -f $F/gateway.stay
[[ -f $F/pid ]] && print "$n is open (process $(<$F/pid))" || { print "it did not open"; if (( real )); then head -5 $F/err.log | python3 -I ${0:A:h}/real.py clean $F/home; else head -5 $F/err.log; fi; exit 1 }
