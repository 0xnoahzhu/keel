#!/bin/zsh
# quit.sh NAME...: ends these copies of the app, and nothing else.
# quit.sh NAME stay: the mock gateway of a rehearsal goes on for a quarter of an hour; open.sh NAME without "new" comes back to its orders.
# quit.sh NAME forget: also deletes the data, the pictures and the output of this one copy.
H=${0:A:h:h:h:h}/.build/hand
forget=0; [[ $# == 2 && $2 == forget ]] && { forget=1; set -- $1 }
stay=0; [[ $# == 2 && $2 == stay ]] && { stay=1; set -- $1 }
for n in $@; do
  F=$H/run/$n; p=0
  (( stay )) && { [[ -f $F/gateway.pid ]] || { print "$n has no mock gateway"; exit 1 }; : > $F/gateway.stay }
  if [[ -f $F/pid ]]; then
    p=$(<$F/pid); [[ "$(ps -o command= -p $p)" == *"${$(readlink $H/run):-$H}/_app/Keel.app/"* ]] && kill $p && print "ended $n ($p)"
    rm -f $F/pid
  else print "$n is not open"; fi
  (( stay )) || rm -f $F/gateway.stay
  if [[ -f $F/gateway.pid ]] && (( ! stay )); then   # the mock gateway of a rehearsal ends by itself with the app; this is for one that did not
    g=$(<$F/gateway.pid); for i in {1..20}; do kill -0 $g 2>/dev/null || break; sleep 0.1; done
    [[ "$(ps -o command= -p $g)" == *"/_app/KeelRehearsal --port-file $F/"* ]] && kill $g && print "ended its mock gateway ($g)"
    rm -f $F/gateway.pid
  fi
  if (( forget )); then
    [[ $n =~ '^[A-Za-z0-9][A-Za-z0-9-]*$' && -d $F ]] || { print "no copy is called $n"; exit 1 }
    for i in {1..50}; do (( p )) && kill -0 $p 2>/dev/null || break; sleep 0.1; done
    (( p )) && kill -0 $p 2>/dev/null && { print "$n does not end: nothing was deleted"; exit 1 }
    rm -rf ${F:?}; print "forgot $n"
  fi
done
