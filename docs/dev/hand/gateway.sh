#!/bin/zsh
# gateway.sh NAME WORDS...: something happens at the mock gateway of a rehearsal, or it tells what it saw. "gateway.sh NAME help" lists the words.
[[ $1 =~ '^mock-[A-Za-z0-9-]+$' ]] || { print "usage: gateway.sh mock-NAME WORDS (help lists them)"; exit 1 }
H=${0:A:h:h:h:h}/.build/hand; F=$(readlink $H/run)/$1; n=$1; shift
[[ -f $F/gateway.pid ]] && kill -0 $(<$F/gateway.pid) 2>/dev/null || { print "$n has no mock gateway: open.sh $n rehearse"; exit 1 }
(( $# )) || set -- help
rm -f $F/gateway.answer; print -r -- "$*" > $F/gateway.ask.new; mv $F/gateway.ask.new $F/gateway.ask
for i in {1..300}; do
  [[ -f $F/gateway.answer ]] && { cat $F/gateway.answer; rm -f $F/gateway.answer; exit 0 }
  kill -0 $(<$F/gateway.pid) 2>/dev/null || { print "THE MOCK GATEWAY HAS ENDED"; tail -5 $F/gateway.log; exit 1 }
  sleep 0.1
done
print "no answer in thirty seconds"; exit 1
