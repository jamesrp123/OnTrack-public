#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp Shared/*.json Shared/*.tsv Shared/*.txt "$work/"
cp Tests/podcast-transcripts.swift "$work/main.swift"
sed '/^extension Store/,$d' App/PodcastRefresh.swift > "$work/Feed.swift"
swiftc -module-cache-path "${TMPDIR:-/tmp}/ontrack-swift-cache" -enable-bare-slash-regex \
  Shared/{PersonalConfig,ITEPlan,HabitRamp,CriticalCareReading,CheckoffSync,GuidelineChecklist,Models,EchoBoardPlan,Pregnancy,GestationSizes,FamilyMirror,Fuel,Training,Curriculum,SpeakCourse,ExerciseLog,LiftGuidance,BeginnerProgram,PodcastStudy,Podcasts,PodcastTranscript,Reminders}.swift \
  App/PodcastTranscriptLoader.swift "$work/Feed.swift" "$work/main.swift" -o "$work/check"
"$work/check" "$@"
