#!/bin/zsh
# quit.sh NAME...: ends these copies of the app, and nothing else.
H=${0:A:h:h:h:h}/.build/hand
for n in $@; do
  F=$H/run/$n; [[ -f $F/pid ]] || { print "$n is not open"; continue }
  p=$(<$F/pid); [[ "$(ps -o command= -p $p)" == *"${$(readlink $H/run):-$H}/_app/Keel.app/"* ]] && kill $p && print "ended $n ($p)"
  rm -f $F/pid
done
