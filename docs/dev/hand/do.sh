#!/bin/zsh
# do.sh NAME: reads commands from standard input, one per line, lets that copy do them and prints what happened.
F=${0:A:h:h:h:h}/.build/hand/run/$1
if [[ -e $F/real && -z ${KEEL_HAND_CLEANED:-} ]]; then   # a copy on a real IB Gateway: nothing is printed that was not cleaned
  setopt pipefail
  KEEL_HAND_CLEANED=1 zsh ${0:A} "$@" 2>&1 | python3 -I ${0:A:h}/real.py clean $F/home; exit $?
fi
[[ -f $F/pid ]] || { print "$1 is not open"; exit 1 }
rm -f $F/answer; cat > $F/ask.new; mv $F/ask.new $F/ask
for i in {1..2400}; do
  if [[ -f $F/answer ]]; then
    cat $F/answer; rm -f $F/answer
    [[ -s $F/err.log ]] && { print -- "--- error log:"; tail -5 $F/err.log | cut -c1-300 }
    exit 0
  fi
  kill -0 $(<$F/pid) 2>/dev/null || { print "THE APP HAS ENDED"; tail -20 $F/err.log | cut -c1-300; exit 1 }
  sleep 0.1
done
print "no answer in four minutes"; exit 1
