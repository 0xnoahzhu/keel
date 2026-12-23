#!/bin/zsh
# quit.sh NAME...: ends these copies of the app, and nothing else.
# quit.sh NAME forget: also deletes the data, the pictures and the output of this one copy.
H=${0:A:h:h:h:h}/.build/hand
forget=0; [[ $# == 2 && $2 == forget ]] && { forget=1; set -- $1 }
for n in $@; do
  F=$H/run/$n; p=0
  if [[ -f $F/pid ]]; then
    p=$(<$F/pid); [[ "$(ps -o command= -p $p)" == *"${$(readlink $H/run):-$H}/_app/Keel.app/"* ]] && kill $p && print "ended $n ($p)"
    rm -f $F/pid
  else print "$n is not open"; fi
  if (( forget )); then
    [[ $n =~ '^[A-Za-z0-9][A-Za-z0-9-]*$' && -d $F ]] || { print "no copy is called $n"; exit 1 }
    for i in {1..50}; do (( p )) && kill -0 $p 2>/dev/null || break; sleep 0.1; done
    (( p )) && kill -0 $p 2>/dev/null && { print "$n does not end: nothing was deleted"; exit 1 }
    rm -rf ${F:?}; print "forgot $n"
  fi
done
