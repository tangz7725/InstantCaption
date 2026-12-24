#!/bin/bash
set -eu
mkdir -p .build/samples
say -v Samantha -o .build/samples/en.aiff 'The meeting starts at nine. Please share your screen.'
say -v Kyoko -o .build/samples/ja.aiff '会議は九時からです。画面を共有してください。'
say -v Yuna -o .build/samples/ko.aiff '회의는 아홉 시에 시작합니다. 화면을 공유해 주세요.'
ls -lh .build/samples
