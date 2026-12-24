#!/bin/zsh
# prepare.sh [Keel.app]: makes the copy of the app that the hand uses, in .build/hand/run/_app. Without an app it takes the debug build
# of this repository, so build first (swift build --disable-sandbox --jobs 4 -Xswiftc -warnings-as-errors). The copy has no Dock icon and
# an id of its own, so that nothing mixes with the Keel of the owner. Run it again after every build you want to try.
set -eu
R=${0:A:h:h:h:h}; H=$R/.build/hand; mkdir -p $H
# The app, the hand, the data and the output of the copies lie on the inner disk, "run" is a link to it: before an opened app may touch
# a file on an external drive macOS asks the person at the Mac, once for every identifier, and the start waits for the answer.
if [[ ! -L $H/run ]]; then
  [[ -d $H/run ]] && mv $H/run $H/run-until-$(date +%m%d-%H%M%S)
  ln -s ${TMPDIR:-/tmp/}keel-hand-$(print -rn -- $H | shasum | cut -c1-12) $H/run
fi
D=$(readlink $H/run)/_app; mkdir -p $D
for f in $H/run/*/pid(N); do kill -0 $(<$f) 2>/dev/null && { print "${f:h:t} is still open: quit.sh ${f:h:t}" >&2; exit 1 }; done
if (( $# )); then rm -rf $D/Keel.app; ditto $1 $D/Keel.app
else zsh $R/scripts/make-app.sh --output $D/Keel.app --bin-dir ${KEEL_BIN_DIR:-$R/.build/debug} > $H/make-app.log 2>&1 || { tail -5 $H/make-app.log >&2; exit 1 }; fi
if [[ -x ${KEEL_BIN_DIR:-$R/.build/debug}/KeelRehearsal ]]; then   # the mock gateway of a rehearsal, a program beside the app
  rm -f $D/KeelRehearsal; ditto ${KEEL_BIN_DIR:-$R/.build/debug}/KeelRehearsal $D/KeelRehearsal
fi
P=$D/Keel.app/Contents/Info.plist
/usr/libexec/PlistBuddy -c "Add :LSUIElement bool true" $P 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier app.nevorix.keel.probe" $P
codesign --force --deep --sign - $D/Keel.app 2>/dev/null
[[ $D/hand.dylib -nt ${0:A:h}/hand.m ]] || xcrun clang -fobjc-arc -Wno-deprecated-declarations -dynamiclib -o $D/hand.dylib ${0:A:h}/hand.m \
  -framework AppKit -framework AudioToolbox -framework LocalAuthentication -framework Security -framework UserNotifications
codesign --verify --deep $D/Keel.app && print "ready: $D/Keel.app"
