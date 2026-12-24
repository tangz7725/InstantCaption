#!/bin/bash
set -eu
mkdir -p .build/samples
say -v Samantha -r 215 -o .build/samples/en-fast.aiff 'We need to deploy the new version of the software to the Tokyo data center before Friday, but only after the team has completed the final test. Please do not cancel the meeting at nine. The project budget is fifteen thousand dollars.'
say -v Kyoko -r 215 -o .build/samples/ja-fast.aiff '金曜日までに新しいソフトウェアを東京のデータセンターに導入する必要がありますが、最終テストが終わるまでお待ちください。九時の会議をキャンセルしないでください。予算は一万五千ドルです。'
say -v Yuna -r 215 -o .build/samples/ko-fast.aiff '금요일까지 도쿄 데이터 센터에 새로운 소프트웨어를 설치해야 하지만 최종 테스트가 완료될 때까지 기다려 주세요. 아홉 시 회의를 취소하지 마세요. 예산은 만 오천 달러입니다.'
say -v Daniel -o .build/samples/en-other.aiff 'Let me ask a question.'
say -v 'Eddy (日语（日本）)' -o .build/samples/ja-other.aiff '質問があります。'
say -v 'Eddy (韩语（韩国）)' -o .build/samples/ko-other.aiff '질문이 있습니다.'
swift -module-cache-path .deps/cache scripts/mix.swift
