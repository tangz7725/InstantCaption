#!/bin/bash
set -eu
mkdir -p .build .deps/cache
swiftc -module-cache-path .deps/cache Sources/{Assets,Tap,TranslationEngine,Subtitle}.swift Tests/Unit.swift -o .build/tests
.build/tests
