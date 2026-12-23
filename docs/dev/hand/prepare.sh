#!/bin/zsh
# prepare.sh [Keel.app]: makes the copy of the app that the hand uses, in .build/hand/Keel.app. Without an app it takes the debug build
# of this repository, so build first (swift build --disable-sandbox --jobs 4 -Xswiftc -warnings-as-errors). The copy has no Dock icon and
# an id of its own, so that nothing mixes with the Keel of the owner. Run it again after every build you want to try.
set -eu
R=${0:A:h:h:h:h}; H=$R/.build/hand; mkdir -p $H
# The copies keep their data and their output on the inner disk, "run" is a link to it: on an external drive macOS asks the person at
# the Mac before an opened app may touch a file there, and a start with its output there fails (error -10810).
if [[ ! -L $H/run ]]; then
  [[ -d $H/run ]] && mv $H/run $H/run-until-$(date +%m%d-%H%M%S)
  ln -s ${TMPDIR:-/tmp/}keel-hand-$(print -rn -- $H | shasum | cut -c1-12) $H/run
fi
mkdir -p $(readlink $H/run)
for f in $H/run/*/pid(N); do kill -0 $(<$f) 2>/dev/null && { print "${f:h:t} is still open: quit.sh ${f:h:t}" >&2; exit 1 }; done
if (( $# )); then rm -rf $H/Keel.app; ditto $1 $H/Keel.app
else zsh $R/scripts/make-app.sh --output $H/Keel.app --bin-dir ${KEEL_BIN_DIR:-$R/.build/debug} > $H/make-app.log 2>&1 || { tail -5 $H/make-app.log >&2; exit 1 }; fi
P=$H/Keel.app/Contents/Info.plist
/usr/libexec/PlistBuddy -c "Add :LSUIElement bool true" $P 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.keel.trading.probe" $P
codesign --force --deep --sign - $H/Keel.app 2>/dev/null
[[ $H/hand.dylib -nt ${0:A:h}/hand.m ]] || xcrun clang -fobjc-arc -Wno-deprecated-declarations -dynamiclib -o $H/hand.dylib ${0:A:h}/hand.m \
  -framework AppKit -framework LocalAuthentication -framework Security -framework UserNotifications
codesign --verify --deep $H/Keel.app && print "ready: $H/Keel.app"
