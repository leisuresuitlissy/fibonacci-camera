#!/usr/bin/env bash
# One emulator job: the full lab (run.sh) unless only the Play first-launch check was asked for, then the
# first-launch check (first-launch.sh) on the previous Play bundle and this build's.
FIRST_ONLY="${1:-false}"
if [ "$FIRST_ONLY" != "true" ]; then
  bash .github/gllab/run.sh crooked-light-gl-prototype.apk lab out original.apk previous-gl.apk
fi
mkdir -p out
if [ -f bundletool.jar ]; then
  set --
  [ -f previous-play.aab ] && set -- "previous=previous-play.aab"
  bash .github/gllab/first-launch.sh bundletool.jar out "$@" "new=crooked-light-play.aab"
  cat out/first-launch/first-launch.txt >> out/summary.txt
else
  echo "FAIL  first-launch check: bundletool could not be downloaded" >> out/summary.txt
fi
exit 0
