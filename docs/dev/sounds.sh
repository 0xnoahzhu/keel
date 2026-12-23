#!/bin/zsh
# Puts a family of sounds into the app: turns the ten files <cue>.wav of a folder (48 kHz, stereo) into Sources/KeelCore/Sounds/<cue>.caf,
# Apple Lossless, bit for bit. Nothing else has to change for another family; build and run the suite SoundFileTests afterwards.
# usage: zsh docs/dev/sounds.sh <folder with the ten .wav>
set -eu
(( $# == 1 )) && [[ -d $1 ]] || { print "usage: zsh docs/dev/sounds.sh <folder with the ten .wav>" >&2; exit 2 }
from=${1:A}; R=${0:A:h:h:h}; to=$R/Sources/KeelCore/Sounds
cues=(fill order reject priceAlert optionRisk connectionLost marginWarning systemNotice lock unlock)   # the cases of KeelSoundCue
for c in $cues; do
  [[ -f $from/$c.wav ]] || { print "missing: $c.wav" >&2; exit 1 }
  about=$(/usr/bin/afinfo $from/$c.wav)
  [[ $about == *"2 ch,  48000 Hz"* ]] || { print "$c.wav is not 48 kHz and stereo" >&2; exit 1 }
done
new=$(mktemp -d ${TMPDIR:-/tmp}/keel-sounds.XXXXXX)
for c in $cues; do
  bits=24; [[ $(/usr/bin/afinfo $from/$c.wav) == *"16-bit"* ]] && bits=16
  /usr/bin/afconvert -f caff -d alac-$bits $from/$c.wav $new/$c.caf 2>/dev/null || /usr/bin/afconvert -f caff -d alac $from/$c.wav $new/$c.caf
done
mkdir -p $to
for c in $cues; do cp $new/$c.caf $to/$c.caf; rm -f -- "$new/$c.caf"; done
rmdir $new
print "ten sounds are in ${to#$R/}"
