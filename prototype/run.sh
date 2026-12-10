#!/bin/sh
set -eu
cd "$(dirname "$0")"
if [ ! -x '.build/Maie.app/Contents/MacOS/Maie' ]; then
    sh build.sh
fi
open '.build/Maie.app'
